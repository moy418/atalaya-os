package app.atalaya.tv.video;

/** Reads the picture size out of an H.264 SPS (with cropping), enough to configure MediaCodec. */
final class SpsParser {
    private SpsParser() {}

    private static final class Bits {
        private final byte[] b;
        private int pos;
        Bits(byte[] b) { this.b = b; }
        int bit() {
            int byteIndex = pos >> 3;
            if (byteIndex >= b.length) throw new IllegalArgumentException("SPS too short");
            int v = (b[byteIndex] >> (7 - (pos & 7))) & 1;
            pos++;
            return v;
        }
        int bits(int n) { int v = 0; for (int i = 0; i < n; i++) v = (v << 1) | bit(); return v; }
        int ue() {
            int zeros = 0;
            while (bit() == 0) { zeros++; if (zeros > 31) throw new IllegalArgumentException("bad exp-golomb"); }
            return (int) ((1L << zeros) - 1 + bits(zeros));
        }
        int se() { int k = ue(); return (k & 1) == 1 ? (k + 1) / 2 : -(k / 2); }
    }

    /** Removes emulation prevention bytes (00 00 03). */
    private static byte[] rbsp(byte[] nal) {
        byte[] out = new byte[nal.length];
        int n = 0, zeros = 0;
        for (byte x : nal) {
            if (zeros >= 2 && x == 3) { zeros = 0; continue; }
            out[n++] = x;
            zeros = x == 0 ? zeros + 1 : 0;
        }
        byte[] r = new byte[n];
        System.arraycopy(out, 0, r, 0, n);
        return r;
    }

    static int[] size(byte[] sps) {
        Bits r = new Bits(rbsp(sps));
        r.bits(8); // NAL header
        int profile = r.bits(8);
        r.bits(16); // constraint flags + level
        r.ue(); // sps id
        int chromaFormat = 1;
        if (profile == 100 || profile == 110 || profile == 122 || profile == 244 || profile == 44 || profile == 83
                || profile == 86 || profile == 118 || profile == 128 || profile == 138 || profile == 139 || profile == 134) {
            chromaFormat = r.ue();
            if (chromaFormat == 3) r.bit();
            r.ue(); r.ue(); r.bit();
            if (r.bit() == 1) {
                int lists = chromaFormat != 3 ? 8 : 12;
                for (int i = 0; i < lists; i++) {
                    if (r.bit() == 1) {
                        int size = i < 6 ? 16 : 64, last = 8, next = 8;
                        for (int j = 0; j < size; j++) {
                            if (next != 0) next = (last + r.se() + 256) % 256;
                            last = next == 0 ? last : next;
                        }
                    }
                }
            }
        }
        r.ue(); // log2_max_frame_num
        int pocType = r.ue();
        if (pocType == 0) r.ue();
        else if (pocType == 1) { r.bit(); r.se(); r.se(); int n = r.ue(); for (int i = 0; i < n; i++) r.se(); }
        r.ue(); r.bit(); // max refs, gaps
        int wMbs = r.ue() + 1;
        int hMapUnits = r.ue() + 1;
        int frameMbsOnly = r.bit();
        if (frameMbsOnly == 0) r.bit();
        r.bit(); // direct_8x8
        int w = wMbs * 16, h = (2 - frameMbsOnly) * hMapUnits * 16;
        if (r.bit() == 1) {
            int cl = r.ue(), cr = r.ue(), ct = r.ue(), cb = r.ue();
            int cropX = chromaFormat == 0 || chromaFormat == 3 ? 1 : 2;
            int cropY = (chromaFormat == 1 ? 2 : 1) * (2 - frameMbsOnly);
            if (chromaFormat == 0) cropY = 2 - frameMbsOnly;
            w -= (cl + cr) * cropX;
            h -= (ct + cb) * cropY;
        }
        return new int[]{w, h};
    }
}
