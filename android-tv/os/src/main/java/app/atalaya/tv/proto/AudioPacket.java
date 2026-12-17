package app.atalaya.tv.proto;

/**
 * u8 flags | u32 BE seq | u64 BE pts µs | raw Opus frame.
 */
public final class AudioPacket {
    public final int flags;
    public final long seq;
    public final long ptsMicros;
    public final byte[] data;
    public final int offset;
    public final int length;
    public final long receivedNanos;

    private AudioPacket(int flags, long seq, long ptsMicros, byte[] data, int offset, int length) {
        this.flags = flags;
        this.seq = seq;
        this.ptsMicros = ptsMicros;
        this.data = data;
        this.offset = offset;
        this.length = length;
        this.receivedNanos = System.nanoTime();
    }

    public static AudioPacket parse(byte[] b, int len) {
        if (len < 13) throw new IllegalArgumentException("short audio packet");
        int flags = b[0] & 0xFF;
        long seq = ((b[1] & 0xFFL) << 24) | ((b[2] & 0xFFL) << 16) | ((b[3] & 0xFFL) << 8) | (b[4] & 0xFFL);
        long pts = 0;
        for (int i = 5; i < 13; i++) pts = (pts << 8) | (b[i] & 0xFFL);
        return new AudioPacket(flags, seq, pts, b, 13, len - 13);
    }
}
