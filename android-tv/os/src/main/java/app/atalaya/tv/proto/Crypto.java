package app.atalaya.tv.proto;

import org.bouncycastle.crypto.agreement.X25519Agreement;
import org.bouncycastle.crypto.digests.SHA256Digest;
import org.bouncycastle.crypto.generators.HKDFBytesGenerator;
import org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters;
import org.bouncycastle.crypto.params.Ed25519PublicKeyParameters;
import org.bouncycastle.crypto.params.HKDFParameters;
import org.bouncycastle.crypto.params.X25519PrivateKeyParameters;
import org.bouncycastle.crypto.params.X25519PublicKeyParameters;
import org.bouncycastle.crypto.signers.Ed25519Signer;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;

/**
 * Same construction as AtalayaKit/Crypto.swift:
 * Ed25519 long-term identities (CryptoKit's Curve25519.Signing), X25519 ephemerals, HKDF-SHA256 with
 * salt = SHA256(transcript | "|code:" + code), info "atalaya c2s" / "atalaya s2c".
 * Pure Java (BouncyCastle lightweight API) so it works on every API level.
 */
public final class Crypto {
    private Crypto() {}

    public static final SecureRandom RANDOM = new SecureRandom();

    // MARK: Identity (Ed25519)

    public static final class Identity {
        private final Ed25519PrivateKeyParameters priv;
        public final byte[] publicKey;

        public Identity(byte[] seed32) {
            priv = new Ed25519PrivateKeyParameters(seed32, 0);
            publicKey = priv.generatePublicKey().getEncoded();
        }

        public static byte[] newSeed() {
            return new Ed25519PrivateKeyParameters(RANDOM).getEncoded();
        }

        public byte[] sign(byte[] data) {
            Ed25519Signer s = new Ed25519Signer();
            s.init(true, priv);
            s.update(data, 0, data.length);
            return s.generateSignature();
        }
    }

    public static boolean verify(byte[] signature, byte[] data, byte[] publicKey) {
        try {
            if (publicKey == null || publicKey.length != 32 || signature == null || signature.length != 64) return false;
            Ed25519Signer s = new Ed25519Signer();
            s.init(false, new Ed25519PublicKeyParameters(publicKey, 0));
            s.update(data, 0, data.length);
            return s.verifySignature(signature);
        } catch (RuntimeException e) {
            return false;
        }
    }

    /** "3F2A-91C0", same as Identity.fingerprint in Swift. */
    public static String fingerprint(byte[] publicKey) {
        byte[] h = sha256(publicKey);
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < 4; i++) sb.append(String.format("%02X", h[i] & 0xFF));
        return sb.substring(0, 4) + "-" + sb.substring(4, 8);
    }

    // MARK: Ephemeral key agreement (X25519)

    public static final class Ephemeral {
        private final X25519PrivateKeyParameters priv;
        public final byte[] publicKey;

        public Ephemeral() { this(new X25519PrivateKeyParameters(RANDOM)); }

        /** A fixed key, for the shared protocol vectors in tests only. */
        public Ephemeral(byte[] private32) { this(new X25519PrivateKeyParameters(private32, 0)); }

        private Ephemeral(X25519PrivateKeyParameters p) {
            priv = p;
            publicKey = p.generatePublicKey().getEncoded();
        }

        public byte[] agree(byte[] peerPublic) {
            X25519Agreement a = new X25519Agreement();
            a.init(priv);
            byte[] out = new byte[a.getAgreementSize()];
            a.calculateAgreement(new X25519PublicKeyParameters(peerPublic, 0), out, 0);
            return out;
        }
    }

    // MARK: Handshake

    public static byte[] transcript(byte[] clientEph, byte[] serverEph, byte[] clientId, byte[] serverId) {
        ByteArrayOutputStream t = new ByteArrayOutputStream();
        t.write("atalaya-handshake-v1".getBytes(StandardCharsets.UTF_8), 0, 20);
        t.write(clientEph, 0, clientEph.length);
        t.write(serverEph, 0, serverEph.length);
        t.write(clientId, 0, clientId.length);
        t.write(serverId, 0, serverId.length);
        return t.toByteArray();
    }

    /** Viewer side: send with c2s, receive with s2c. */
    public static SecureChannel clientChannel(Ephemeral eph, byte[] peerEph, byte[] transcript, String code) {
        byte[][] k = deriveKeys(eph.agree(peerEph), transcript, code);
        return new SecureChannel(k[0], k[1]);
    }

    /** {c2s, s2c}: HKDF-SHA256(shared, salt = SHA256(transcript | "|code:" + code), info "atalaya c2s"/"atalaya s2c"). */
    public static byte[][] deriveKeys(byte[] shared, byte[] transcript, String code) {
        ByteArrayOutputStream saltInput = new ByteArrayOutputStream();
        saltInput.write(transcript, 0, transcript.length);
        byte[] suffix = ("|code:" + (code == null ? "" : code)).getBytes(StandardCharsets.UTF_8);
        saltInput.write(suffix, 0, suffix.length);
        byte[] salt = sha256(saltInput.toByteArray());
        byte[] c2s = hkdf(shared, salt, "atalaya c2s".getBytes(StandardCharsets.UTF_8));
        byte[] s2c = hkdf(shared, salt, "atalaya s2c".getBytes(StandardCharsets.UTF_8));
        return new byte[][]{c2s, s2c};
    }

    static byte[] hkdf(byte[] ikm, byte[] salt, byte[] info) {
        HKDFBytesGenerator g = new HKDFBytesGenerator(new SHA256Digest());
        g.init(new HKDFParameters(ikm, salt, info));
        byte[] out = new byte[32];
        g.generateBytes(out, 0, 32);
        return out;
    }

    public static byte[] sha256(byte[] data) {
        SHA256Digest d = new SHA256Digest();
        d.update(data, 0, data.length);
        byte[] out = new byte[32];
        d.doFinal(out, 0);
        return out;
    }
}
