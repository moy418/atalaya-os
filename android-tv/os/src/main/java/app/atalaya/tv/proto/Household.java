package app.atalaya.tv.proto;

import java.nio.charset.StandardCharsets;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/**
 * Optional "household key" proof for HELLO (protocol v1, field householdProof). The public build ships
 * without a key, so it always pairs with the 6-digit code; the HMAC helper stays for the shared test vectors.
 */
public final class Household {
    private Household() {}

    /** No key is compiled into the public build: always null, so the host asks for the pairing code. */
    public static String helloProof(byte[] ephemeralKey, byte[] identityKey) {
        return null;
    }

    /** HMAC-SHA256(key, "atalaya-household-v1" + ephemeralKey + identityKey). */
    public static byte[] helloProof(byte[] key, byte[] ephemeralKey, byte[] identityKey) throws Exception {
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(key, "HmacSHA256"));
        mac.update("atalaya-household-v1".getBytes(StandardCharsets.US_ASCII));
        mac.update(ephemeralKey);
        mac.update(identityKey);
        return mac.doFinal();
    }
}
