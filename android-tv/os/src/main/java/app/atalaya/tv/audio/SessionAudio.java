package app.atalaya.tv.audio;

import java.util.Locale;

import app.atalaya.tv.net.HostConnection;
import app.atalaya.tv.net.HostStore;
import app.atalaya.tv.proto.AudioPacket;

/**
 * Manages the session's Opus audio player lifecycle, host capability state, and remote mute sync.
 */
public final class SessionAudio {
    private AudioPlayer audioPlayer;
    private boolean hostSupportsAudio;
    private int sampleRate = 48000;
    private int channels = 2;
    private int frameMs = 20;

    public void configure(String audioCodec, int sampleRate, int channels, int frameMs) {
        this.hostSupportsAudio = "opus".equalsIgnoreCase(audioCodec);
        this.sampleRate = sampleRate;
        this.channels = channels;
        this.frameMs = frameMs;
    }

    public void reset() {
        stop();
        hostSupportsAudio = false;
    }

    public boolean hostSupportsAudio() {
        return hostSupportsAudio;
    }

    public int sampleRate() {
        return sampleRate;
    }

    public int channels() {
        return channels;
    }

    public void sync(boolean streaming, boolean soundEnabled) {
        if (!streaming || !hostSupportsAudio || !soundEnabled) {
            stop();
            return;
        }
        if (audioPlayer == null) {
            audioPlayer = new AudioPlayer(sampleRate, channels, frameMs);
            audioPlayer.start();
        }
    }

    public void stop() {
        AudioPlayer ap = audioPlayer;
        audioPlayer = null;
        if (ap != null) ap.stop();
    }

    public void submit(AudioPacket packet) {
        AudioPlayer ap = audioPlayer;
        if (ap != null) ap.submit(packet);
    }

    public void syncRemoteMute(HostConnection conn, boolean soundEnabled) {
        if (conn != null && hostSupportsAudio && !soundEnabled) {
            conn.sendAudioControl(false);
        }
    }

    public void toggle(HostStore store, HostConnection conn, boolean streaming) {
        boolean on = !store.soundEnabled();
        store.setSoundEnabled(on);
        sync(streaming, on);
        if (conn != null && hostSupportsAudio) {
            conn.sendAudioControl(on);
        }
    }

    public String statsSummary() {
        AudioPlayer ap = audioPlayer;
        if (ap == null) return "audio=off";
        return String.format(Locale.US,
                "audioRecv=%d audioDec=%d audioDrop=%d audioLost=%d audioUnderrun=%d audioDecName=%s",
                ap.packetsReceived, ap.framesDecoded, ap.packetsDropped, ap.packetsLost,
                ap.underruns, ap.decoderName());
    }
}
