package app.atalaya.tv.proto;

import java.util.ArrayList;
import java.util.List;

/**
 * u8 flags (bit 0 = keyframe) | u64 pts µs | u8 n | n × (u16 len, parameter set) | AVCC NAL units.
 * The AVCC sample is turned into Annex B in place: every 4-byte length becomes 00 00 00 01.
 */
public final class VideoPacket {
    public final boolean keyframe;
    public final long ptsMicros;
    public final List<byte[]> parameterSets;
    public final byte[] data;
    public final int offset;
    public final int length;
    public final long receivedNanos;

    private VideoPacket(boolean keyframe, long pts, List<byte[]> sets, byte[] data, int offset, int length) {
        this.keyframe = keyframe;
        this.ptsMicros = pts;
        this.parameterSets = sets;
        this.data = data;
        this.offset = offset;
        this.length = length;
        this.receivedNanos = System.nanoTime();
    }

    public static VideoPacket parse(byte[] b, int len) {
        if (len < 10) throw new IllegalArgumentException("short video packet");
        int p = 0;
        boolean key = (b[p++] & 1) == 1;
        long pts = 0;
        for (int i = 0; i < 8; i++) pts = (pts << 8) | (b[p++] & 0xFF);
        int n = b[p++] & 0xFF;
        List<byte[]> sets = new ArrayList<>(n);
        for (int i = 0; i < n; i++) {
            if (p + 2 > len) throw new IllegalArgumentException("truncated parameter set");
            int l = ((b[p] & 0xFF) << 8) | (b[p + 1] & 0xFF);
            p += 2;
            if (p + l > len) throw new IllegalArgumentException("truncated parameter set");
            byte[] s = new byte[l];
            System.arraycopy(b, p, s, 0, l);
            sets.add(s);
            p += l;
        }
        int start = p;
        // AVCC -> Annex B, in place.
        while (p + 4 <= len) {
            int nal = ((b[p] & 0xFF) << 24) | ((b[p + 1] & 0xFF) << 16) | ((b[p + 2] & 0xFF) << 8) | (b[p + 3] & 0xFF);
            b[p] = 0; b[p + 1] = 0; b[p + 2] = 0; b[p + 3] = 1;
            if (nal < 0 || p + 4 + nal > len) throw new IllegalArgumentException("bad NAL length");
            p += 4 + nal;
        }
        return new VideoPacket(key, pts, sets, b, start, len - start);
    }

    /** Parameter set with a start code, for csd-0 / csd-1. */
    public static byte[] annexB(byte[] nal) {
        byte[] out = new byte[nal.length + 4];
        out[3] = 1;
        System.arraycopy(nal, 0, out, 4, nal.length);
        return out;
    }
}
