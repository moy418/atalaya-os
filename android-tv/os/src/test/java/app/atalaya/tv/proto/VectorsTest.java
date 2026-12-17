package app.atalaya.tv.proto;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;

import java.io.InputStream;
import java.nio.charset.StandardCharsets;

/**
 * The shared protocol vectors: the same file the PC (atalaya-host/tests/test_vectores.py) and the Mac (AtalayaKit)
 * check. A copy lives in src/test/resources; refresh it from atalaya-host/tests/vectores/ when the protocol changes.
 */
public class VectorsTest {
    private static JSONObject v() throws Exception {
        try (InputStream in = VectorsTest.class.getClassLoader().getResourceAsStream("protocolo-v1.json")) {
            return new JSONObject(new String(in.readAllBytes(), StandardCharsets.UTF_8));
        }
    }

    private static byte[] x(String hex) {
        byte[] b = new byte[hex.length() / 2];
        for (int i = 0; i < b.length; i++) b[i] = (byte) Integer.parseInt(hex.substring(2 * i, 2 * i + 2), 16);
        return b;
    }

    private static String hex(byte[] b) {
        StringBuilder sb = new StringBuilder();
        for (byte c : b) sb.append(String.format("%02x", c));
        return sb.toString();
    }

    @Test public void messageTypes() throws Exception {
        JSONObject t = v().getJSONObject("tipos");
        assertEquals(t.getInt("HELLO"), Proto.HELLO);
        assertEquals(t.getInt("HELLO_ACK"), Proto.HELLO_ACK);
        assertEquals(t.getInt("AUTH"), Proto.AUTH);
        assertEquals(t.getInt("SESSION_CONFIG"), Proto.SESSION_CONFIG);
        assertEquals(t.getInt("AUTH_FAILED"), Proto.AUTH_FAILED);
        assertEquals(t.getInt("VIDEO"), Proto.VIDEO);
        assertEquals(t.getInt("AUDIO"), Proto.AUDIO);
        assertEquals(t.getInt("REQUEST_KEYFRAME"), Proto.REQUEST_KEYFRAME);
        assertEquals(t.getInt("AUDIO_CONTROL"), Proto.AUDIO_CONTROL);
        assertEquals(t.getInt("INPUT"), Proto.INPUT);
        assertEquals(t.getInt("SCREEN_SIZE"), Proto.SCREEN_SIZE);
        assertEquals(t.getInt("TEXT_FOCUS"), Proto.TEXT_FOCUS);
        assertEquals(t.getInt("DISPLAY_SCALE"), Proto.DISPLAY_SCALE);
        assertEquals(t.getInt("CLIPBOARD"), Proto.CLIPBOARD);
        assertEquals(t.getInt("APP_LIST_REQUEST"), Proto.APP_LIST_REQUEST);
        assertEquals(t.getInt("APP_LIST"), Proto.APP_LIST);
        assertEquals(t.getInt("FOCUS_APP"), Proto.FOCUS_APP);
        assertEquals(t.getInt("FRONT_APP"), Proto.FRONT_APP);
        assertEquals(t.getInt("PING"), Proto.PING);
        assertEquals(t.getInt("PONG"), Proto.PONG);
        assertEquals(t.getInt("INSTALLED_APPS_REQUEST"), Proto.INSTALLED_APPS_REQUEST);
        assertEquals(t.getInt("INSTALLED_APPS"), Proto.INSTALLED_APPS);
        assertEquals(t.getInt("LAUNCH_APP"), Proto.LAUNCH_APP);
    }

    @Test public void handshakeKeysAndSignature() throws Exception {
        JSONObject s = v().getJSONObject("saludo"), k = s.getJSONObject("privadas_de_prueba");
        Crypto.Ephemeral client = new Crypto.Ephemeral(x(k.getString("efimera_visor")));
        Crypto.Ephemeral host = new Crypto.Ephemeral(x(k.getString("efimera_host")));
        Crypto.Identity clientId = new Crypto.Identity(x(k.getString("identidad_visor")));
        assertEquals(s.getString("efimera_visor_pub"), hex(client.publicKey));
        assertEquals(s.getString("efimera_host_pub"), hex(host.publicKey));
        assertEquals(s.getString("identidad_visor_pub"), hex(clientId.publicKey));

        byte[] tr = Crypto.transcript(client.publicKey, host.publicKey, clientId.publicKey,
                x(s.getString("identidad_host_pub")));
        assertEquals(s.getString("transcript"), hex(tr));
        byte[] shared = client.agree(host.publicKey);
        assertEquals(s.getString("secreto_x25519"), hex(shared));
        assertTrue(Crypto.verify(x(s.getString("firma_host_del_transcript")), tr, x(s.getString("identidad_host_pub"))));

        byte[][] keys = Crypto.deriveKeys(shared, tr, null);
        assertEquals(s.getString("llave_c2s"), hex(keys[0]));
        assertEquals(s.getString("llave_s2c"), hex(keys[1]));
        byte[][] withCode = Crypto.deriveKeys(shared, tr, "123456");
        assertEquals(s.getJSONObject("con_codigo_123456").getString("llave_c2s"), hex(withCode[0]));
    }

    @Test public void sealedMessages() throws Exception {
        JSONObject all = v(), s = all.getJSONObject("saludo");
        SecureChannel viewer = new SecureChannel(x(s.getString("llave_c2s")), x(s.getString("llave_s2c")));
        SecureChannel host = new SecureChannel(x(s.getString("llave_s2c")), x(s.getString("llave_c2s")));
        JSONArray msgs = all.getJSONObject("cifrado").getJSONArray("mensajes");
        for (int i = 0; i < msgs.length(); i++) {
            JSONObject m = msgs.getJSONObject(i);
            byte[] clear = m.getString("claro").getBytes(StandardCharsets.UTF_8);
            byte[] sealed = viewer.seal(m.getInt("tipo"), clear);
            assertEquals(m.getString("sellado_hex"), hex(sealed));
            assertArrayEquals(clear, host.open(m.getInt("tipo"), sealed, sealed.length));
        }
    }

    @Test public void videoAndAudioPackets() throws Exception {
        JSONObject all = v(), vp = all.getJSONObject("video_packet"), ap = all.getJSONObject("audio_packet");
        byte[] vb = x(vp.getString("bytes_hex"));
        VideoPacket p = VideoPacket.parse(vb, vb.length);
        assertEquals(vp.getBoolean("keyframe"), p.keyframe);
        assertEquals(vp.getLong("pts_micros"), p.ptsMicros);
        assertEquals(2, p.parameterSets.size());
        assertEquals("6742", hex(p.parameterSets.get(0)));
        byte[] sample = new byte[p.length];
        System.arraycopy(p.data, p.offset, sample, 0, p.length);
        assertEquals(vp.getString("muestra_hex"), hex(sample));

        byte[] ab = x(ap.getString("bytes_hex"));
        AudioPacket a = AudioPacket.parse(ab, ab.length);
        assertEquals(ap.getLong("seq"), a.seq);
        assertEquals(ap.getLong("pts_micros"), a.ptsMicros);
        byte[] opus = new byte[a.length];
        System.arraycopy(a.data, a.offset, opus, 0, a.length);
        assertEquals(ap.getString("opus_hex"), hex(opus));
    }

    @Test public void householdKey() throws Exception {
        JSONObject h = v().getJSONObject("llave_de_la_casa");
        byte[] proof = Household.helloProof(x(h.getString("llave_hex")), x(h.getString("efimera_hex")),
                x(h.getString("identidad_hex")));
        assertEquals(h.getString("prueba_hello_hex"), hex(proof));
    }
}
