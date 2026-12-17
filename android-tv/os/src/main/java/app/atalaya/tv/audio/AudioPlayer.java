package app.atalaya.tv.audio;

import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioTrack;
import android.media.MediaCodec;
import android.media.MediaFormat;
import android.os.Build;
import android.os.Process;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.TimeUnit;

import app.atalaya.tv.L;
import app.atalaya.tv.proto.AudioPacket;

/**
 * Low-latency Opus audio decoder (MediaCodec) + PCM playback (AudioTrack).
 * Keeps a small bounded jitter queue (<= 80 ms) and drops the oldest packet when full
 * so audio never accumulates lag behind video.
 */
public final class AudioPlayer {
    private static final String TAG = "AtalayaAudio";
    private static final String MIME = MediaFormat.MIMETYPE_AUDIO_OPUS;
    private static final int MAX_QUEUE_FRAMES = 4; // 4 * 20 ms = 80 ms bounded buffer

    private final int sampleRate;
    private final int channels;
    private final int frameMs;
    private final ArrayBlockingQueue<AudioPacket> queue = new ArrayBlockingQueue<>(5);
    private final ConcurrentHashMap<Long, Long> arrival = new ConcurrentHashMap<>();

    private volatile boolean running;
    private volatile MediaCodec codec;
    private volatile AudioTrack track;
    private final Object codecLock = new Object();
    private Thread inputThread, outputThread;
    private String decoderName;

    private long expectedSeq = -1;
    private long lastEnqueuedAtNanos;

    // Telemetry
    public volatile int packetsReceived;
    public volatile int packetsDropped;
    public volatile int packetsLost;
    public volatile int framesDecoded;
    public volatile long bytesWritten;
    public volatile int underruns;
    public volatile long decodeLatencyMicrosSum;
    public volatile int decodeLatencySamples;

    public AudioPlayer(int sampleRate, int channels, int frameMs) {
        this.sampleRate = sampleRate > 0 ? sampleRate : 48000;
        this.channels = channels > 0 ? channels : 2;
        this.frameMs = frameMs > 0 ? frameMs : 20;
    }

    public String decoderName() { return decoderName; }

    public void start() {
        if (running) return;
        running = true;
        inputThread = new Thread(this::inputLoop, "atalaya-audio-in");
        inputThread.setPriority(Thread.MAX_PRIORITY);
        inputThread.start();
    }

    /** From the network reader thread. */
    public void submit(AudioPacket p) {
        if (!running) return;
        packetsReceived++;
        if (expectedSeq >= 0) {
            long delta = (p.seq - expectedSeq) & 0xFFFFFFFFL;
            if (delta > 0 && delta < 10_000) {
                packetsLost += (int) delta;
            }
        }
        expectedSeq = (p.seq + 1) & 0xFFFFFFFFL;
        // Bound latency: keep at most MAX_QUEUE_FRAMES (80 ms) queued by dropping oldest packets.
        while (queue.size() >= MAX_QUEUE_FRAMES) {
            if (queue.poll() != null) packetsDropped++;
        }
        if (!queue.offer(p)) {
            packetsDropped++;
        }
    }

    public void stop() {
        running = false;
        queue.clear();
        try { if (inputThread != null) inputThread.join(500); } catch (InterruptedException ignored) {}
        releaseResources();
        L.i(TAG, "stopped (recv=" + packetsReceived + " dec=" + framesDecoded
                + " drop=" + packetsDropped + " lost=" + packetsLost + " underruns=" + underruns + ")");
    }

    private void inputLoop() {
        try { Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO); } catch (Throwable ignored) {}
        boolean primed = false;
        while (running) {
            AudioPacket p;
            try {
                p = queue.poll(100, TimeUnit.MILLISECONDS);
            } catch (InterruptedException e) {
                break;
            }
            if (!running) break;
            if (p == null) {
                if (System.nanoTime() - lastEnqueuedAtNanos > 250_000_000L) {
                    primed = false;
                }
                continue;
            }
            if (!primed) {
                // Brief 40 ms (2-packet) prime on start or after idle gap to absorb jitter without lag.
                long primeDeadline = System.nanoTime() + 60_000_000L;
                while (running && queue.isEmpty() && System.nanoTime() < primeDeadline) {
                    try { Thread.sleep(5); } catch (InterruptedException ignored) { break; }
                }
                primed = true;
            }
            lastEnqueuedAtNanos = System.nanoTime();
            try {
                if (codec == null || track == null) {
                    configure();
                }
                feed(p);
            } catch (Exception e) {
                L.w(TAG, "audio decode error, resetting: " + e);
                releaseResources();
                queue.clear();
                primed = false;
            }
        }
    }

    private void feed(AudioPacket p) throws Exception {
        MediaCodec c = codec;
        if (c == null) return;
        int index = c.dequeueInputBuffer(30_000);
        if (index < 0) {
            packetsDropped++;
            return;
        }
        ByteBuffer buf = c.getInputBuffer(index);
        if (buf == null) return;
        buf.clear();
        if (p.length > buf.remaining()) {
            c.queueInputBuffer(index, 0, 0, p.ptsMicros, 0);
            packetsDropped++;
            return;
        }
        buf.put(p.data, p.offset, p.length);
        arrival.put(p.ptsMicros, p.receivedNanos);
        c.queueInputBuffer(index, 0, p.length, p.ptsMicros, 0);
    }

    private void configure() throws Exception {
        releaseResources();

        int frameBytes = (sampleRate * frameMs / 1000) * channels * 2;
        int channelMask = channels == 1 ? AudioFormat.CHANNEL_OUT_MONO : AudioFormat.CHANNEL_OUT_STEREO;
        int minBuf = AudioTrack.getMinBufferSize(sampleRate, channelMask, AudioFormat.ENCODING_PCM_16BIT);
        if (minBuf <= 0) minBuf = frameBytes * 4;
        int targetBuf = Math.max(minBuf, frameBytes * 4); // ~80 ms or device minimum

        AudioTrack t = buildAudioTrack(channelMask, targetBuf, true);
        boolean lowLatency = true;
        if (t == null || t.getState() != AudioTrack.STATE_INITIALIZED) {
            if (t != null) { try { t.release(); } catch (Exception ignored) {} }
            lowLatency = false;
            int fallbackBuf = Math.max(minBuf * 2, frameBytes * 5);
            t = buildAudioTrack(channelMask, fallbackBuf, false);
            targetBuf = fallbackBuf;
        }
        if (t == null || t.getState() != AudioTrack.STATE_INITIALIZED) {
            if (t != null) { try { t.release(); } catch (Exception ignored) {} }
            throw new IllegalStateException("AudioTrack failed to initialize");
        }
        t.play();
        track = t;

        MediaCodec c = MediaCodec.createDecoderByType(MIME);
        MediaFormat f = MediaFormat.createAudioFormat(MIME, sampleRate, channels);
        f.setByteBuffer("csd-0", ByteBuffer.wrap(opusHead(sampleRate, channels)));
        f.setByteBuffer("csd-1", longLeBuffer(0L));
        f.setByteBuffer("csd-2", longLeBuffer(80_000_000L));
        f.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 4096);
        c.configure(f, null, null, 0);
        c.start();
        decoderName = c.getName();
        synchronized (codecLock) { codec = c; }

        int bufFrames = Build.VERSION.SDK_INT >= 23 ? t.getBufferSizeInFrames() : targetBuf / (channels * 2);
        L.i(TAG, "configured decoder=" + decoderName + " rate=" + sampleRate + " ch=" + channels
                + " trackBufBytes=" + targetBuf + " trackFrames=" + bufFrames + " lowLatency=" + lowLatency);

        final MediaCodec started = c;
        final AudioTrack activeTrack = t;
        outputThread = new Thread(() -> outputLoop(started, activeTrack), "atalaya-audio-out");
        outputThread.setPriority(Thread.MAX_PRIORITY);
        outputThread.start();
    }

    private AudioTrack buildAudioTrack(int channelMask, int bufSize, boolean lowLatency) {
        try {
            AudioAttributes attrs = new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                    .build();
            AudioFormat fmt = new AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(sampleRate)
                    .setChannelMask(channelMask)
                    .build();
            AudioTrack.Builder b = new AudioTrack.Builder()
                    .setAudioAttributes(attrs)
                    .setAudioFormat(fmt)
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .setBufferSizeInBytes(bufSize);
            if (lowLatency && Build.VERSION.SDK_INT >= 26) {
                b.setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY);
            }
            return b.build();
        } catch (Throwable err) {
            L.w(TAG, "AudioTrack build failed (lowLatency=" + lowLatency + "): " + err);
            return null;
        }
    }

    private void outputLoop(MediaCodec c, AudioTrack t) {
        try { Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO); } catch (Throwable ignored) {}
        MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
        byte[] pcm = new byte[8192];
        while (running && codec == c) {
            int index;
            try {
                index = c.dequeueOutputBuffer(info, 50_000);
            } catch (Exception e) {
                break;
            }
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                try {
                    L.i(TAG, "output format: " + c.getOutputFormat());
                } catch (Exception ignored) {}
                continue;
            }
            if (index < 0) continue;
            try {
                if (info.size > 0) {
                    ByteBuffer out = c.getOutputBuffer(index);
                    if (out != null) {
                        if (pcm.length < info.size) pcm = new byte[info.size];
                        out.position(info.offset);
                        out.limit(info.offset + info.size);
                        out.get(pcm, 0, info.size);
                        int written = t.write(pcm, 0, info.size, AudioTrack.WRITE_BLOCKING);
                        if (written > 0) bytesWritten += written;
                    }
                    Long arrived = arrival.remove(info.presentationTimeUs);
                    if (arrived != null) {
                        decodeLatencyMicrosSum += (System.nanoTime() - arrived) / 1000;
                        decodeLatencySamples++;
                    }
                    if (arrival.size() > 120) arrival.clear();
                    framesDecoded++;
                    if (Build.VERSION.SDK_INT >= 24) {
                        underruns = t.getUnderrunCount();
                    }
                }
                c.releaseOutputBuffer(index, false);
            } catch (Exception e) {
                if (running) L.w(TAG, "audio output failed: " + e);
                break;
            }
        }
    }

    private void releaseResources() {
        MediaCodec c;
        synchronized (codecLock) {
            c = codec;
            codec = null;
        }
        AudioTrack t = track;
        track = null;
        if (t != null) {
            try { t.pause(); } catch (Exception ignored) {}
            try { t.flush(); } catch (Exception ignored) {}
        }
        if (outputThread != null) {
            try { outputThread.join(300); } catch (InterruptedException ignored) {}
            outputThread = null;
        }
        if (c != null) {
            try { c.stop(); } catch (Exception ignored) {}
            try { c.release(); } catch (Exception ignored) {}
        }
        if (t != null) {
            try { t.release(); } catch (Exception ignored) {}
        }
        arrival.clear();
    }

    /** RFC 7845 OpusHead identification header (19 bytes, little-endian fields). */
    private static byte[] opusHead(int rate, int channels) {
        ByteBuffer b = ByteBuffer.allocate(19).order(ByteOrder.LITTLE_ENDIAN);
        b.put(new byte[]{'O', 'p', 'u', 's', 'H', 'e', 'a', 'd'});
        b.put((byte) 1);               // version
        b.put((byte) channels);        // channel count
        b.putShort((short) 0);         // pre-skip
        b.putInt(rate);                // input sample rate
        b.putShort((short) 0);         // output gain
        b.put((byte) 0);               // mapping family 0
        return b.array();
    }

    private static ByteBuffer longLeBuffer(long v) {
        ByteBuffer b = ByteBuffer.allocate(8).order(ByteOrder.nativeOrder());
        b.putLong(v);
        b.flip();
        return b;
    }
}
