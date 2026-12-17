package app.atalaya.tv.proto;

import org.bouncycastle.crypto.InvalidCipherTextException;
import org.bouncycastle.crypto.modes.ChaCha20Poly1305;
import org.bouncycastle.crypto.params.AEADParameters;
import org.bouncycastle.crypto.params.KeyParameter;

import java.security.GeneralSecurityException;

import javax.crypto.Cipher;
import javax.crypto.spec.IvParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * ChaCha20-Poly1305 with a per-direction counter nonce (4 zero bytes | u64 big-endian counter) and the
 * message type byte as AAD. Output is ciphertext | 16-byte tag, like CryptoKit's box.ciphertext + box.tag.
 *
 * Uses the platform's native implementation (Conscrypt/BoringSSL, Android 9+) when it is there, which is
 * several times faster for 4K video on 32-bit TV chips, and BouncyCastle otherwise.
 * seal() must only be called from one thread, open() from one (possibly other) thread.
 */
public final class SecureChannel {
    private final byte[] sendKey;
    private final byte[] receiveKey;
    private long sendCounter = 0;
    private long receiveCounter = 0;
    private final Aead sendAead;
    private final Aead receiveAead;

    public static volatile String implementation = "?";

    SecureChannel(byte[] sendKey, byte[] receiveKey) {
        this.sendKey = sendKey;
        this.receiveKey = receiveKey;
        Aead s = PlatformAead.create(sendKey);
        Aead r = s == null ? null : PlatformAead.create(receiveKey);
        if (s == null || r == null || !PlatformAead.selfTest()) {
            s = new BcAead(sendKey);
            r = new BcAead(receiveKey);
            implementation = "BouncyCastle";
        } else {
            implementation = "platform";
        }
        sendAead = s;
        receiveAead = r;
    }

    private static byte[] nonce(long counter) {
        byte[] n = new byte[12];
        for (int i = 0; i < 8; i++) n[4 + i] = (byte) (counter >>> (56 - 8 * i));
        return n;
    }

    public byte[] seal(int type, byte[] plaintext) throws GeneralSecurityException {
        byte[] n = nonce(sendCounter++);
        return sendAead.seal(n, new byte[]{(byte) type}, plaintext, 0, plaintext.length);
    }

    /** Opens message[0..len). Throws on authentication failure. */
    public byte[] open(int type, byte[] message, int len) throws GeneralSecurityException {
        if (len < 16) throw new GeneralSecurityException("short message");
        byte[] n = nonce(receiveCounter++);
        return receiveAead.open(n, new byte[]{(byte) type}, message, 0, len);
    }

    interface Aead {
        byte[] seal(byte[] nonce, byte[] aad, byte[] in, int off, int len) throws GeneralSecurityException;
        byte[] open(byte[] nonce, byte[] aad, byte[] in, int off, int len) throws GeneralSecurityException;
    }

    static final class BcAead implements Aead {
        private final KeyParameter key;
        private final ChaCha20Poly1305 c = new ChaCha20Poly1305();

        BcAead(byte[] key) { this.key = new KeyParameter(key); }

        private byte[] run(boolean enc, byte[] nonce, byte[] aad, byte[] in, int off, int len) throws GeneralSecurityException {
            c.init(enc, new AEADParameters(key, 128, nonce, aad));
            byte[] out = new byte[c.getOutputSize(len)];
            int n = c.processBytes(in, off, len, out, 0);
            try {
                n += c.doFinal(out, n);
            } catch (InvalidCipherTextException e) {
                throw new GeneralSecurityException("decrypt failed", e);
            }
            if (n == out.length) return out;
            byte[] r = new byte[n];
            System.arraycopy(out, 0, r, 0, n);
            return r;
        }

        @Override public byte[] seal(byte[] nonce, byte[] aad, byte[] in, int off, int len) throws GeneralSecurityException {
            return run(true, nonce, aad, in, off, len);
        }

        @Override public byte[] open(byte[] nonce, byte[] aad, byte[] in, int off, int len) throws GeneralSecurityException {
            return run(false, nonce, aad, in, off, len);
        }
    }

    static final class PlatformAead implements Aead {
        private final SecretKeySpec key;
        private final Cipher cipher;

        private PlatformAead(byte[] key, Cipher cipher) {
            this.key = new SecretKeySpec(key, "ChaCha20");
            this.cipher = cipher;
        }

        static PlatformAead create(byte[] key) {
            try {
                return new PlatformAead(key, Cipher.getInstance("ChaCha20/Poly1305/NoPadding"));
            } catch (Throwable t) {
                return null;
            }
        }

        private static Boolean selfTestResult;

        /** Checks the platform cipher against BouncyCastle once (same output, and opens what BC sealed). */
        static synchronized boolean selfTest() {
            if (selfTestResult != null) return selfTestResult;
            boolean ok;
            try {
                byte[] key = new byte[32];
                for (int i = 0; i < 32; i++) key[i] = (byte) (i * 7 + 1);
                byte[] nonce = nonce(0x0102030405L);
                byte[] aad = {10};
                byte[] msg = new byte[1000];
                for (int i = 0; i < msg.length; i++) msg[i] = (byte) i;
                PlatformAead p = create(key);
                BcAead b = new BcAead(key);
                byte[] a = p.seal(nonce, aad, msg, 0, msg.length);
                byte[] c = b.seal(nonce, aad, msg, 0, msg.length);
                ok = java.util.Arrays.equals(a, c)
                        && java.util.Arrays.equals(p.open(nonce, aad, c, 0, c.length), msg);
            } catch (Throwable t) {
                ok = false;
            }
            selfTestResult = ok;
            return ok;
        }

        @Override public byte[] seal(byte[] nonce, byte[] aad, byte[] in, int off, int len) throws GeneralSecurityException {
            cipher.init(Cipher.ENCRYPT_MODE, key, new IvParameterSpec(nonce));
            cipher.updateAAD(aad);
            return cipher.doFinal(in, off, len);
        }

        @Override public byte[] open(byte[] nonce, byte[] aad, byte[] in, int off, int len) throws GeneralSecurityException {
            cipher.init(Cipher.DECRYPT_MODE, key, new IvParameterSpec(nonce));
            cipher.updateAAD(aad);
            return cipher.doFinal(in, off, len);
        }
    }
}
