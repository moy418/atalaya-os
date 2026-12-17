package app.atalaya.tv.net;

import app.atalaya.tv.L;

import org.bouncycastle.util.encoders.Base64;
import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.DataInputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.SocketException;
import java.net.UnknownHostException;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.LinkedBlockingQueue;

import app.atalaya.tv.proto.AudioPacket;
import app.atalaya.tv.proto.Crypto;
import app.atalaya.tv.proto.Proto;
import app.atalaya.tv.proto.SecureChannel;
import app.atalaya.tv.proto.VideoPacket;

/**
 * Viewer side of the Atalaya protocol over a plain TCP socket: hello, pairing code, auth, then video in and
 * input out. Mirrors Viewer/Net/ViewerConnection.swift. Listener calls come from the network threads.
 */
public final class HostConnection {
    private static final String TAG = "AtalayaNet";

    public static final class OpenApp {
        public final int pid;
        public final String name;
        public final String title;
        public final String address;
        public final boolean onWorkspace;
        public final android.graphics.Bitmap icon;   // real app icon from the host, or null

        public OpenApp(int pid, String name, String title, String address, boolean onWorkspace,
                       android.graphics.Bitmap icon) {
            this.pid = pid;
            this.name = name;
            this.title = title;
            this.address = address;
            this.onWorkspace = onWorkspace;
            this.icon = icon;
        }
    }

    public static final class InstalledApp {
        public final String id;
        public final String name;
        public final android.graphics.Bitmap icon;   // real app icon from the host, or null

        public InstalledApp(String id, String name, android.graphics.Bitmap icon) {
            this.id = id;
            this.name = name;
            this.icon = icon;
        }
    }

    /** The host sends each app's icon as a base64 PNG in "icon" (optional). */
    static android.graphics.Bitmap decodeIcon(JSONObject a) {
        String b64 = a.optString("icon", "");
        if (b64.isEmpty()) return null;
        try {
            byte[] png = android.util.Base64.decode(b64, android.util.Base64.DEFAULT);
            return android.graphics.BitmapFactory.decodeByteArray(png, 0, png.length);
        } catch (IllegalArgumentException e) {
            return null;
        }
    }

    public interface Listener {
        void onNeedsCode(String hostName);
        void onSessionConfig(int pixelWidth, int pixelHeight, int fps, String codec, String hostName,
                             String audioCodec, int audioSampleRate, int audioChannels, int audioFrameMs,
                             boolean workspace, double displayScale);
        /** On the reader thread. */
        void onVideo(VideoPacket packet);
        /** On the reader thread. */
        void onAudio(AudioPacket packet);
        void onTextFocus(boolean focused);
        void onDisplayScale(double scale);
        void onAppList(List<OpenApp> apps);
        void onInstalledApps(List<InstalledApp> apps);
        default void onLockState(boolean locked) {}
        void onPong(long rttMicros);
        /** reason is null for a clean close after streaming. */
        void onClosed(String reason, boolean wasStreaming);
    }

    public interface PinStore {
        byte[] pinnedKey(String hostID);
        void pin(String hostID, String hostName, byte[] key);
    }

    public static final class HelloParams {
        public String deviceName;
        public int pixelWidth, pixelHeight, maxFps;
        public double density;
    }

    private final String host;
    private final int port;
    private final HelloParams params;
    private final Crypto.Identity identity;
    private final PinStore pins;
    private final Listener listener;
    private final Crypto.Ephemeral ephemeral = new Crypto.Ephemeral();

    private volatile Socket socket;
    private volatile boolean closed;
    private volatile boolean streaming;
    private volatile String failReason;
    private volatile SecureChannel channel;
    private byte[] transcript;
    private String hostID, hostName = "la computadora";
    private byte[] hostKey;
    private Thread reader, writer;
    private final LinkedBlockingQueue<Object[]> outbox = new LinkedBlockingQueue<>();

    public volatile long bytesReceived;

    public HostConnection(String host, int port, HelloParams params, Crypto.Identity identity, PinStore pins, Listener listener) {
        this.host = host;
        this.port = port;
        this.params = params;
        this.identity = identity;
        this.pins = pins;
        this.listener = listener;
    }

    public String hostName() { return hostName; }
    public String hostID() { return hostID; }
    public boolean isStreaming() { return streaming; }

    public void start() {
        reader = new Thread(this::run, "atalaya-read");
        reader.setPriority(Thread.MAX_PRIORITY);
        reader.start();
    }

    private void run() {
        try {
            Socket s = new Socket();
            socket = s;
            s.setTcpNoDelay(true);
            s.setKeepAlive(true);
            s.setReceiveBufferSize(4 * 1024 * 1024);
            try { s.setTrafficClass(0x10 | 0x08); } catch (Exception ignored) {}
            s.connect(new InetSocketAddress(host, port), 6000);
            if (closed) { s.close(); return; }
            OutputStream out = new BufferedOutputStream(s.getOutputStream(), 64 * 1024);
            writer = new Thread(() -> writeLoop(out), "atalaya-write");
            writer.setPriority(Thread.MAX_PRIORITY - 1);
            writer.start();
            sendHello();
            readLoop(new DataInputStream(new BufferedInputStream(s.getInputStream(), 256 * 1024)));
        } catch (UnknownHostException e) {
            fail("No encontré la dirección " + host + ".");
        } catch (java.net.SocketTimeoutException e) {
            if (failReason == null) failReason = "La computadora no respondió. Revisa que Atalaya esté abierto en ella y en la misma red.";
        } catch (java.net.ConnectException e) {
            if (failReason == null) failReason = "No se pudo conectar con " + host + ". ¿Está abierto Atalaya en la computadora?";
        } catch (EOFException | SocketException e) {
            // closed by either side
        } catch (Exception e) {
            L.w(TAG, "connection error", e);
            if (failReason == null && !streaming) failReason = "Se perdió la conexión: " + e.getMessage();
        } finally {
            finish();
        }
    }

    // MARK: Reading

    private void readLoop(DataInputStream in) throws IOException {
        byte[] header = new byte[5];
        while (!closed) {
            in.readFully(header);
            int len = ((header[0] & 0xFF) << 24) | ((header[1] & 0xFF) << 16) | ((header[2] & 0xFF) << 8) | (header[3] & 0xFF);
            int type = header[4] & 0xFF;
            if (len < 0 || len > Proto.MAX_PAYLOAD) throw new IOException("bad frame length " + len);
            byte[] body = new byte[len];
            in.readFully(body);
            bytesReceived += len + 5;
            if (Proto.isPlaintext(type)) {
                handle(type, body, len);
                continue;
            }
            SecureChannel ch = channel;
            if (ch == null) throw new IOException("encrypted frame before the handshake");
            byte[] plain;
            try {
                plain = ch.open(type, body, len);
            } catch (GeneralSecurityException e) {
                failReason = "No se pudo descifrar el mensaje de la computadora.";
                throw new IOException(e);
            }
            // Every encrypted frame must be opened (the nonce counter advances), even types we ignore.
            handle(type, plain, plain.length);
        }
    }

    private void handle(int type, byte[] body, int len) {
        try {
            switch (type) {
                case Proto.HELLO_ACK:
                    handleAck(json(body, len));
                    break;
                case Proto.AUTH_FAILED: {
                    String reason = json(body, len).optString("reason", "");
                    fail(Proto.translateReason(reason));
                    break;
                }
                case Proto.SESSION_CONFIG: {
                    JSONObject c = json(body, len);
                    if (!streaming && hostID != null && hostKey != null) pins.pin(hostID, hostName, hostKey);
                    streaming = true;
                    String audioCodec = c.optString("audioCodec", "");
                    if (audioCodec.isEmpty()) audioCodec = null;
                    boolean workspace = c.optBoolean("workspace", false);
                    double displayScale = c.optDouble("displayScale", 0.0);
                    listener.onSessionConfig(c.getInt("pixelWidth"), c.getInt("pixelHeight"), c.optInt("fps", 60),
                            c.optString("codec", "h264"), hostName, audioCodec,
                            c.optInt("audioSampleRate", 48000), c.optInt("audioChannels", 2),
                            c.optInt("audioFrameMs", 20), workspace, displayScale);
                    break;
                }
                case Proto.VIDEO:
                    listener.onVideo(VideoPacket.parse(body, len));
                    break;
                case Proto.AUDIO:
                    listener.onAudio(AudioPacket.parse(body, len));
                    break;
                case Proto.TEXT_FOCUS:
                    listener.onTextFocus(json(body, len).optBoolean("focused", false));
                    break;
                case Proto.DISPLAY_SCALE: {
                    double scale = json(body, len).optDouble("scale", 0.0);
                    if (scale > 0.0) listener.onDisplayScale(scale);
                    break;
                }
                case Proto.LOCK_STATE:
                    listener.onLockState(json(body, len).optBoolean("locked", false));
                    break;
                case Proto.APP_LIST: {
                    JSONArray arr = json(body, len).optJSONArray("apps");
                    List<OpenApp> out = new ArrayList<>();
                    if (arr != null) {
                        for (int i = 0; i < arr.length(); i++) {
                            JSONObject a = arr.optJSONObject(i);
                            if (a == null) continue;
                            out.add(new OpenApp(a.optInt("id", 0), a.optString("name", "App"),
                                    a.optString("title", ""), a.optString("address", ""),
                                    a.optBoolean("onWorkspace", false), decodeIcon(a)));
                        }
                    }
                    listener.onAppList(out);
                    break;
                }
                case Proto.INSTALLED_APPS: {
                    JSONArray arr = json(body, len).optJSONArray("apps");
                    List<InstalledApp> out = new ArrayList<>();
                    if (arr != null) {
                        for (int i = 0; i < arr.length(); i++) {
                            JSONObject a = arr.optJSONObject(i);
                            if (a == null) continue;
                            String id = a.optString("id", "");
                            if (!id.isEmpty()) out.add(new InstalledApp(id, a.optString("name", id), decodeIcon(a)));
                        }
                    }
                    listener.onInstalledApps(out);
                    break;
                }
                case Proto.PONG:
                    if (len == 8) {
                        long sent = 0;
                        for (int i = 0; i < 8; i++) sent = (sent << 8) | (body[i] & 0xFF);
                        listener.onPong((System.nanoTime() - sent) / 1000);
                    }
                    break;
                case Proto.PING:
                    send(Proto.PONG, Arrays.copyOf(body, len));
                    break;
                default:
                    break;
            }
        } catch (IllegalArgumentException e) {
            L.w(TAG, "bad message " + type + ": " + e.getMessage());
        } catch (org.json.JSONException e) {
            L.w(TAG, "bad json in " + type + ": " + e.getMessage());
        }
    }

    private static JSONObject json(byte[] b, int len) throws org.json.JSONException {
        return new JSONObject(new String(b, 0, len, StandardCharsets.UTF_8));
    }

    private void handleAck(JSONObject a) throws org.json.JSONException {
        if (a.optInt("version") != Proto.VERSION) {
            fail("La computadora usa otra versión de Atalaya. Actualiza ambas apps.");
            return;
        }
        byte[] sEph = Base64.decode(a.getString("ephemeralKey"));
        byte[] sId = Base64.decode(a.getString("identityKey"));
        byte[] sig = Base64.decode(a.getString("signature"));
        hostName = a.optString("hostName", "la computadora");
        hostID = a.optString("hostID", "");
        transcript = Crypto.transcript(ephemeral.publicKey, sEph, identity.publicKey, sId);
        if (!Crypto.verify(sig, transcript, sId)) {
            fail("No se pudo verificar la identidad de " + hostName + ".");
            return;
        }
        byte[] pinned = pins.pinnedKey(hostID);
        if (pinned != null && !Arrays.equals(pinned, sId)) {
            fail("La identidad de " + hostName + " cambió desde que la vinculaste. Si reinstalaste Atalaya en ella, olvídala en la lista y vincúlala de nuevo.");
            return;
        }
        hostKey = sId;
        serverEphemeral = sEph;
        if (a.optBoolean("needsCode", false)) {
            listener.onNeedsCode(hostName);
        } else {
            finishAuth(null);
        }
    }

    private byte[] serverEphemeral;

    /** The 6 digits the person typed. */
    public void submitCode(String code) {
        new Thread(() -> finishAuth(code), "atalaya-auth").start();
    }

    private synchronized void finishAuth(String code) {
        if (serverEphemeral == null || closed) return;
        try {
            channel = Crypto.clientChannel(ephemeral, serverEphemeral, transcript, code);
            L.i(TAG, "channel uses " + SecureChannel.implementation + " ChaChaPoly");
            JSONObject auth = new JSONObject().put("signature", Base64.toBase64String(identity.sign(transcript)));
            send(Proto.AUTH, auth.toString().getBytes(StandardCharsets.UTF_8));
        } catch (Exception e) {
            fail("No se pudo completar la vinculación.");
        }
    }

    private void sendHello() throws org.json.JSONException {
        JSONObject h = new JSONObject()
                .put("version", Proto.VERSION)
                .put("deviceName", params.deviceName)
                .put("ephemeralKey", Base64.toBase64String(ephemeral.publicKey))
                .put("identityKey", Base64.toBase64String(identity.publicKey))
                .put("screenPixelWidth", params.pixelWidth)
                .put("screenPixelHeight", params.pixelHeight)
                .put("maxFPS", params.maxFps)
                .put("codecs", new JSONArray().put("h264"))
                .put("audioCodecs", new JSONArray().put("opus"))
                .put("density", params.density)
                .put("deviceKind", "tv");
        String proof = app.atalaya.tv.proto.Household.helloProof(ephemeral.publicKey, identity.publicKey);
        if (proof != null) h.put("householdProof", proof);
        send(Proto.HELLO, h.toString().getBytes(StandardCharsets.UTF_8));
    }

    // MARK: Writing

    public void send(int type, byte[] payload) {
        if (closed) return;
        outbox.offer(new Object[]{type, payload});
    }

    public void sendInput(String json) {
        if (streaming) send(Proto.INPUT, json.getBytes(StandardCharsets.UTF_8));
    }

    public void requestKeyframe() {
        if (streaming) send(Proto.REQUEST_KEYFRAME, new byte[0]);
    }

    public void sendAudioControl(boolean enabled) {
        if (!streaming) return;
        try {
            JSONObject o = new JSONObject().put("enabled", enabled);
            send(Proto.AUDIO_CONTROL, o.toString().getBytes(StandardCharsets.UTF_8));
        } catch (org.json.JSONException ignored) {
        }
    }

    public void sendScreenSize(int w, int h, double density) {
        try {
            JSONObject o = new JSONObject().put("pixelWidth", w).put("pixelHeight", h).put("density", density);
            if (streaming) send(Proto.SCREEN_SIZE, o.toString().getBytes(StandardCharsets.UTF_8));
        } catch (org.json.JSONException ignored) {
        }
    }

    public void sendDisplayScale(double scale) {
        if (!streaming) return;
        try {
            JSONObject o = new JSONObject().put("scale", scale);
            send(Proto.DISPLAY_SCALE, o.toString().getBytes(StandardCharsets.UTF_8));
        } catch (org.json.JSONException ignored) {
        }
    }

    public void requestAppList() {
        if (streaming) send(Proto.APP_LIST_REQUEST, new byte[0]);
    }

    public void focusApp(int pid, String address) {
        if (!streaming) return;
        try {
            JSONObject o = new JSONObject().put("pid", pid);
            if (address != null && !address.isEmpty()) o.put("address", address);
            send(Proto.FOCUS_APP, o.toString().getBytes(StandardCharsets.UTF_8));
        } catch (org.json.JSONException ignored) {
        }
    }

    public void requestInstalledApps() {
        if (streaming) send(Proto.INSTALLED_APPS_REQUEST, new byte[0]);
    }

    public void launchApp(String path) {
        if (!streaming || path == null || path.isEmpty()) return;
        try {
            JSONObject o = new JSONObject().put("path", path);
            send(Proto.LAUNCH_APP, o.toString().getBytes(StandardCharsets.UTF_8));
        } catch (org.json.JSONException ignored) {
        }
    }

    public void ping() {
        if (!streaming) return;
        long t = System.nanoTime();
        byte[] b = new byte[8];
        for (int i = 0; i < 8; i++) b[i] = (byte) (t >>> (56 - 8 * i));
        send(Proto.PING, b);
    }

    private void writeLoop(OutputStream out) {
        try {
            while (!closed) {
                Object[] m = outbox.take();
                if (m.length == 0) break;
                writeFrame(out, (Integer) m[0], (byte[]) m[1]);
                // Coalesce whatever else is queued into one flush.
                Object[] more;
                while ((more = outbox.poll()) != null) {
                    if (more.length == 0) { out.flush(); return; }
                    writeFrame(out, (Integer) more[0], (byte[]) more[1]);
                }
                out.flush();
            }
        } catch (InterruptedException ignored) {
        } catch (Exception e) {
            if (!closed) L.w(TAG, "write failed: " + e);
            close();
        }
    }

    private void writeFrame(OutputStream out, int type, byte[] payload) throws IOException, GeneralSecurityException {
        byte[] body = payload;
        if (!Proto.isPlaintext(type)) {
            SecureChannel ch = channel;
            if (ch == null) return;
            body = ch.seal(type, payload);
        }
        int n = body.length;
        out.write(new byte[]{(byte) (n >>> 24), (byte) (n >>> 16), (byte) (n >>> 8), (byte) n, (byte) type});
        out.write(body);
    }

    // MARK: Closing

    private void fail(String reason) {
        if (failReason == null) failReason = reason;
        close();
    }

    public void close() {
        if (closed) return;
        closed = true;
        outbox.offer(new Object[0]);
        try { Socket s = socket; if (s != null) s.close(); } catch (IOException ignored) {}
    }

    private boolean finished;

    private synchronized void finish() {
        closed = true;
        outbox.offer(new Object[0]);
        try { Socket s = socket; if (s != null) s.close(); } catch (IOException ignored) {}
        if (finished) return;
        finished = true;
        listener.onClosed(failReason, streaming);
    }
}
