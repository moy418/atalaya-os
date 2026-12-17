package app.atalaya.tv.video;

import app.atalaya.tv.L;
import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaCodecList;
import android.media.MediaFormat;
import android.os.Build;
import android.view.Surface;

import java.nio.ByteBuffer;
import java.util.Arrays;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.TimeUnit;

import app.atalaya.tv.proto.VideoPacket;

/**
 * H.264 decode straight to a Surface with the low-latency settings Moonlight uses (KEY_LOW_LATENCY,
 * MediaTek's vdec-lowlatency, realtime priority). Parameter sets from keyframes become csd-0/csd-1; a change
 * of SPS/PPS (new size) reconfigures the codec. Frames are rendered as soon as they come out, and when
 * several are ready only the newest is shown.
 */
public final class VideoDecoder {
    private static final String TAG = "AtalayaVideo";
    private static final String MIME = "video/avc";

    public interface Callback {
        /** The decoder needs a fresh keyframe (start, error, overflow). */
        void needKeyframe();
        void onFirstFrame();
    }

    private final Surface surface;
    private final Callback callback;
    private final ArrayBlockingQueue<VideoPacket> queue = new ArrayBlockingQueue<>(12);
    private volatile boolean running;
    private Thread inputThread, outputThread;
    private volatile MediaCodec codec;
    private final Object codecLock = new Object();
    private byte[] sps, pps;
    private int width, height;
    private volatile boolean waitingForKeyframe = true;
    private volatile boolean firstFrameReported;
    private String decoderName;
    private int lowLatencyTry = 0;

    // Stats
    public volatile int framesRendered, framesDropped, framesReceived;
    public volatile long decodeLatencyMicrosSum;
    public volatile int decodeLatencySamples;
    private final java.util.concurrent.ConcurrentHashMap<Long, Long> arrival = new java.util.concurrent.ConcurrentHashMap<>();

    public VideoDecoder(Surface surface, Callback callback) {
        this.surface = surface;
        this.callback = callback;
    }

    public void start() {
        running = true;
        inputThread = new Thread(this::inputLoop, "atalaya-decode-in");
        inputThread.setPriority(Thread.MAX_PRIORITY);
        inputThread.start();
    }

    public String decoderName() { return decoderName; }
    /** Report the next rendered frame through onFirstFrame again. */
    public void expectFirstFrame() { firstFrameReported = false; }
    public int width() { return width; }
    public int height() { return height; }

    /** From the network thread. */
    public void submit(VideoPacket p) {
        framesReceived++;
        if (waitingForKeyframe && !p.keyframe) {
            return;
        }
        if (p.keyframe) waitingForKeyframe = false;
        if (!queue.offer(p)) {
            // Falling behind: drop everything, wait for a keyframe so the reference chain stays intact.
            queue.clear();
            framesDropped++;
            waitingForKeyframe = !p.keyframe;
            if (p.keyframe) queue.offer(p); else callback.needKeyframe();
        }
    }

    public void stop() {
        running = false;
        queue.clear();
        try { if (inputThread != null) inputThread.join(1500); } catch (InterruptedException ignored) {}
        releaseCodec();
    }

    private void inputLoop() {
        while (running) {
            VideoPacket p;
            try {
                p = queue.poll(200, TimeUnit.MILLISECONDS);
            } catch (InterruptedException e) {
                break;
            }
            if (!running) break;
            if (p == null) continue;
            try {
                feed(p);
            } catch (Exception e) {
                L.w(TAG, "decoder error, resetting: " + e);
                releaseCodec();
                sps = null;
                pps = null;
                waitingForKeyframe = true;
                queue.clear();
                if (lowLatencyTry < 2) lowLatencyTry++;
                callback.needKeyframe();
            }
        }
    }

    private void feed(VideoPacket p) throws Exception {
        if (p.keyframe && p.parameterSets.size() >= 2) {
            byte[] newSps = p.parameterSets.get(0), newPps = p.parameterSets.get(1);
            for (byte[] s : p.parameterSets) {
                int t = s.length > 0 ? s[0] & 0x1F : 0;
                if (t == 7) newSps = s; else if (t == 8) newPps = s;
            }
            if (codec == null || !Arrays.equals(newSps, sps) || !Arrays.equals(newPps, pps)) {
                sps = newSps;
                pps = newPps;
                configure();
            }
        }
        MediaCodec c = codec;
        if (c == null) {
            waitingForKeyframe = true;
            callback.needKeyframe();
            return;
        }
        int index = -1;
        long deadline = System.nanoTime() + 500_000_000L;
        while (running && index < 0 && System.nanoTime() < deadline) {
            index = c.dequeueInputBuffer(20_000);
        }
        if (index < 0) {
            L.w(TAG, "no input buffer; dropping until keyframe");
            framesDropped++;
            waitingForKeyframe = true;
            callback.needKeyframe();
            return;
        }
        ByteBuffer buf = c.getInputBuffer(index);
        if (buf == null) return;
        buf.clear();
        if (p.length > buf.remaining()) throw new IllegalStateException("frame larger than input buffer");
        buf.put(p.data, p.offset, p.length);
        long pts = p.ptsMicros;
        arrival.put(pts, p.receivedNanos);
        c.queueInputBuffer(index, 0, p.length, pts, p.keyframe ? MediaCodec.BUFFER_FLAG_KEY_FRAME : 0);
    }

    private void configure() throws Exception {
        releaseCodec();
        int[] wh = SpsParser.size(sps);
        width = wh[0];
        height = wh[1];
        MediaCodec c = null;
        Exception last = null;
        String name = pickDecoder();
        for (int attempt = lowLatencyTry; attempt <= 2; attempt++) {
            try {
                c = name != null ? MediaCodec.createByCodecName(name) : MediaCodec.createDecoderByType(MIME);
                MediaFormat f = MediaFormat.createVideoFormat(MIME, width, height);
                f.setByteBuffer("csd-0", ByteBuffer.wrap(VideoPacket.annexB(sps)));
                f.setByteBuffer("csd-1", ByteBuffer.wrap(VideoPacket.annexB(pps)));
                f.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, Math.max(width * height, 2 * 1024 * 1024));
                if (attempt == 0) {
                    f.setInteger("low-latency", 1);
                    f.setInteger("vdec-lowlatency", 1);
                    if (Build.VERSION.SDK_INT >= 23) f.setInteger(MediaFormat.KEY_PRIORITY, 0);
                } else if (attempt == 1) {
                    f.setInteger("low-latency", 1);
                }
                c.configure(f, surface, null, 0);
                c.start();
                lowLatencyTry = attempt;
                L.i(TAG, "decoder " + c.getName() + " " + width + "x" + height + " low-latency try " + attempt);
                break;
            } catch (Exception e) {
                last = e;
                L.w(TAG, "configure try " + attempt + " failed: " + e);
                if (c != null) { try { c.release(); } catch (Exception ignored) {} }
                c = null;
            }
        }
        if (c == null) throw last != null ? last : new IllegalStateException("no decoder");
        decoderName = c.getName();
        synchronized (codecLock) { codec = c; }
        final MediaCodec started = c;
        outputThread = new Thread(() -> outputLoop(started), "atalaya-decode-out");
        outputThread.setPriority(Thread.MAX_PRIORITY);
        outputThread.start();
    }

    private static String pickDecoder() {
        try {
            MediaCodecList list = new MediaCodecList(MediaCodecList.REGULAR_CODECS);
            String fallback = null;
            for (MediaCodecInfo info : list.getCodecInfos()) {
                if (info.isEncoder()) continue;
                boolean avc = false;
                for (String t : info.getSupportedTypes()) if (t.equalsIgnoreCase(MIME)) avc = true;
                if (!avc) continue;
                String n = info.getName().toLowerCase();
                if (n.contains("secure")) continue;
                boolean software = n.startsWith("omx.google") || n.startsWith("c2.android") || n.contains("ffmpeg");
                if (!software) return info.getName();
                if (fallback == null) fallback = info.getName();
            }
            return fallback;
        } catch (Exception e) {
            return null;
        }
    }

    private void outputLoop(MediaCodec c) {
        MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
        while (running && codec == c) {
            int index;
            try {
                index = c.dequeueOutputBuffer(info, 50_000);
            } catch (Exception e) {
                break;
            }
            if (index < 0) continue;
            // Several frames ready: show only the newest.
            try {
                int next;
                while ((next = c.dequeueOutputBuffer(info, 0)) >= 0) {
                    c.releaseOutputBuffer(index, false);
                    framesDropped++;
                    index = next;
                }
                Long t = arrival.remove(info.presentationTimeUs);
                if (t != null) {
                    decodeLatencyMicrosSum += (System.nanoTime() - t) / 1000;
                    decodeLatencySamples++;
                }
                if (arrival.size() > 120) arrival.clear();
                c.releaseOutputBuffer(index, true);
                framesRendered++;
                if (!firstFrameReported) {
                    firstFrameReported = true;
                    callback.onFirstFrame();
                }
            } catch (Exception e) {
                break;
            }
        }
    }

    private void releaseCodec() {
        MediaCodec c;
        synchronized (codecLock) {
            c = codec;
            codec = null;
        }
        if (c != null) {
            try { if (outputThread != null) outputThread.join(300); } catch (InterruptedException ignored) {}
            try { c.stop(); } catch (Exception ignored) {}
            try { c.release(); } catch (Exception ignored) {}
        }
    }
}
