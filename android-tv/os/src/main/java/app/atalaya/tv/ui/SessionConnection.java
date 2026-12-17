package app.atalaya.tv.ui;

import android.media.MediaCodecInfo;
import android.media.MediaCodecList;
import android.os.Build;
import android.os.Handler;
import android.os.SystemClock;
import android.view.Display;
import android.view.WindowManager;

import java.util.List;
import java.util.Locale;

import app.atalaya.tv.L;
import app.atalaya.tv.audio.SessionAudio;
import app.atalaya.tv.net.HostConnection;
import app.atalaya.tv.net.HostStore;
import app.atalaya.tv.proto.AudioPacket;
import app.atalaya.tv.proto.VideoPacket;
import app.atalaya.tv.video.VideoDecoder;

/**
 * Manages the Atalaya session lifecycle: connecting, pairing, reconnecting, telemetry/stats,
 * stream configuration, and display settings (quality, text size, workspace scale).
 */
public final class SessionConnection implements HostConnection.Listener {
    private static final String TAG = "AtalayaSession";

    public enum Phase { CONNECTING, PAIRING, CHECKING, STREAMING, RECONNECTING, FAILED }

    public interface Callbacks {
        WindowManager windowManager();
        VideoDecoder decoder();
        void setPhase(Phase phase);
        void onNeedsCode(String hostName);
        void onStreamingStarted(String hostName, boolean firstStream);
        void onTextFocus(boolean focused);
        void onLockState(boolean locked);
        void onDisplayScaleApplied();
        void onAppList(List<HostConnection.OpenApp> apps);
        void onInstalledApps(List<HostConnection.InstalledApp> apps);
        void onConnectionDropped();
        void onClosedToFail(String reason);
        void onShowSky();
        void onHideDim();
        void onStatsUpdated(String statsText, boolean visible, boolean refreshOverlay);
        void onBeforeReconnect();
        void onSwitchReset();
    }

    private final Handler main;
    private final HostStore store;
    private final SessionAudio audio;
    private final Callbacks callbacks;

    private HostStore.Host host;
    private HostConnection conn;
    private Phase phase = Phase.CONNECTING;
    private int reconnectAttempt;
    private boolean everStreamed;
    private boolean started;

    private int streamW = 1920, streamH = 1080, streamFps = 60;
    private int requestW, requestH, requestFps;
    private boolean hostIsWorkspace;
    private boolean appliedSavedScale;
    private int currentScalePercent = 150;

    private long lastPongAt, rttMicros;
    private int lastFrames;
    private long lastBytes, lastStatsAt;
    private float fps;
    private float mbps;
    private long lastKeyframeRequest;
    private long lastFrameRenderedAt;
    private int statsLogCounter;

    private final Runnable statsTick = new Runnable() {
        @Override public void run() {
            long now = SystemClock.uptimeMillis();
            VideoDecoder d = callbacks.decoder();
            HostConnection c = conn;
            String statsText = null;
            if (d != null && c != null && phase == Phase.STREAMING) {
                float secs = lastStatsAt == 0 ? 1 : (now - lastStatsAt) / 1000f;
                int frames = d.framesRendered;
                fps = (frames - lastFrames) / secs;
                if (frames != lastFrames) lastFrameRenderedAt = now;
                long bytes = c.bytesReceived;
                mbps = (bytes - lastBytes) * 8 / 1e6f / secs;
                lastFrames = frames;
                lastBytes = bytes;
                c.ping();
                int samples = d.decodeLatencySamples;
                long lat = samples > 0 ? d.decodeLatencyMicrosSum / samples / 1000 : 0;
                d.decodeLatencyMicrosSum = 0;
                d.decodeLatencySamples = 0;
                statsText = String.format(Locale.US, "%d fps  ·  %d ms red  ·  %d ms decodificar  ·  %.1f Mb/s  ·  %d×%d",
                        Math.round(fps), rttMicros / 1000, lat, mbps, d.width(), d.height());
                if (++statsLogCounter % 5 == 0) {
                    L.i("AtalayaStats", String.format(Locale.US,
                            "fps=%.1f rtt=%dms decode=%dms mbps=%.1f size=%dx%d frames=%d recv=%d dropped=%d dec=%s %s",
                            fps, rttMicros / 1000, lat, mbps, d.width(), d.height(), frames,
                            d.framesReceived, d.framesDropped, d.decoderName(), audio.statsSummary()));
                }
                // Dead link: no pong for a while.
                if (now - lastPongAt > 8000) {
                    L.w(TAG, "no pong for 8 s, reconnecting");
                    c.close();
                }
                // Frames arrive but nothing renders: ask for a keyframe.
                if (d.framesReceived > 0 && now - lastFrameRenderedAt > 4000 && mbps > 0.05f) requestKeyframe(false);
            } else {
                lastFrames = d != null ? d.framesRendered : 0;
                lastBytes = c != null ? c.bytesReceived : 0;
            }
            lastStatsAt = now;
            callbacks.onStatsUpdated(statsText, store.showStats() && phase == Phase.STREAMING, true);
            main.postDelayed(this, 1000);
        }
    };

    public SessionConnection(Handler main, HostStore store, HostStore.Host host,
                             SessionAudio audio, Callbacks callbacks) {
        this.main = main;
        this.store = store;
        this.host = host;
        this.audio = audio;
        this.callbacks = callbacks;
    }

    public HostStore.Host host() { return host; }
    public HostConnection connection() { return conn; }
    public Phase phase() { return phase; }
    public void setPhaseState(Phase p) { phase = p; }
    public int streamW() { return streamW; }
    public int streamH() { return streamH; }
    public float fps() { return fps; }
    public long rttMicros() { return rttMicros; }
    public boolean hostIsWorkspace() { return hostIsWorkspace; }
    public int currentScalePercent() { return currentScalePercent; }
    public int requestW() { return requestW; }
    public int requestH() { return requestH; }
    public boolean everStreamed() { return everStreamed; }
    public boolean isStreaming() { return phase == Phase.STREAMING; }

    public void start() {
        started = true;
        reconnectAttempt = 0;
        connect();
        main.post(statsTick);
    }

    public void stop() {
        started = false;
        main.removeCallbacksAndMessages(null);
        close();
    }

    public void retry() {
        reconnectAttempt = 0;
        callbacks.setPhase(Phase.CONNECTING);
        connect();
    }

    public void connect() {
        close();
        hostIsWorkspace = false;
        appliedSavedScale = false;
        callbacks.onSwitchReset();
        computeRequest();
        HostConnection.HelloParams p = new HostConnection.HelloParams();
        p.deviceName = HostStore.deviceName();
        p.pixelWidth = requestW;
        p.pixelHeight = requestH;
        p.maxFps = requestFps;
        p.density = density();
        L.i(TAG, "connecting to " + host.address + ":" + host.port + " as " + p.deviceName + " " + requestW + "x" + requestH
                + "@" + requestFps + " density " + p.density);
        conn = new HostConnection(host.address, host.port, p, store.identity(), store, this);
        lastPongAt = SystemClock.uptimeMillis();
        if (phase != Phase.RECONNECTING) callbacks.setPhase(Phase.CONNECTING);
        conn.start();
    }

    public void close() {
        audio.stop();
        HostConnection c = conn;
        conn = null;
        if (c != null) c.close();
    }

    public void submitCode(String code) {
        if (phase != Phase.PAIRING || conn == null) return;
        callbacks.setPhase(Phase.CHECKING);
        conn.submitCode(code);
    }

    public void sendInput(String json) {
        HostConnection c = conn;
        if (c != null) c.sendInput(json);
    }

    public void requestKeyframe(boolean force) {
        long now = SystemClock.uptimeMillis();
        if (!force && now - lastKeyframeRequest < 500) return;
        lastKeyframeRequest = now;
        HostConnection c = conn;
        if (c != null) c.requestKeyframe();
    }

    public void requestAppLists() {
        HostConnection c = conn;
        if (c != null) {
            c.requestAppList();
            c.requestInstalledApps();
        }
    }

    public void focusApp(int pid, String address) {
        HostConnection c = conn;
        if (c != null) c.focusApp(pid, address);
    }

    public void launchApp(String id) {
        HostConnection c = conn;
        if (c != null) c.launchApp(id);
    }

    public void toggleSound() {
        audio.toggle(store, conn, phase == Phase.STREAMING);
    }

    public void cycleTextSize() {
        int next = SessionOverlay.nextTextSize(store.textSize());
        store.setTextSize(next);
        HostConnection c = conn;
        if (c != null) c.sendScreenSize(requestW, requestH, density());
    }

    public void cycleWorkspaceScale() {
        currentScalePercent = SessionOverlay.nextScalePreset(currentScalePercent);
        store.setWorkspaceScalePercent(host.id, currentScalePercent);
        HostConnection c = conn;
        if (c != null) c.sendDisplayScale(currentScalePercent / 100.0);
    }

    public void cycleQuality() {
        String q = store.quality();
        String effective = "auto".equals(q) ? autoQuality(requestW, requestH) : q;
        store.setQuality("4k".equals(effective) ? "1080" : "4k");
        // fps only travels in hello: start a fresh session.
        reconnectAttempt = 0;
        callbacks.setPhase(Phase.RECONNECTING);
        callbacks.onBeforeReconnect();
        callbacks.onShowSky();
        callbacks.onHideDim();
        connect();
    }

    public void switchTo(HostStore.Host nextHost) {
        close();
        audio.reset();
        hostIsWorkspace = false;
        appliedSavedScale = false;
        callbacks.onSwitchReset();
        host = nextHost;
        everStreamed = false;
        reconnectAttempt = 0;
        callbacks.onShowSky();
        callbacks.setPhase(Phase.CONNECTING);
        connect();
    }

    public SessionOverlay.State overlayState(boolean scrollMode, boolean dragMode) {
        SessionOverlay.State s = new SessionOverlay.State();
        s.host = host;
        s.streamW = streamW;
        s.streamH = streamH;
        s.fps = fps;
        s.rttMicros = rttMicros;
        s.hostIsWorkspace = hostIsWorkspace;
        s.currentScalePercent = currentScalePercent;
        s.requestW = requestW;
        s.requestH = requestH;
        s.scrollMode = scrollMode;
        s.dragMode = dragMode;
        return s;
    }

    private boolean current(HostConnection c) {
        return c != null && c == conn;
    }

    private void computeRequest() {
        Display d = callbacks.windowManager().getDefaultDisplay();
        int pw = 1920, ph = 1080;
        if (Build.VERSION.SDK_INT >= 23) {
            // El panel más grande que ofrece la tele (aunque Android haya forzado la interfaz a 1080p con `wm size`).
            pw = 0; ph = 0;
            for (Display.Mode m : d.getSupportedModes()) {
                int w = Math.max(m.getPhysicalWidth(), m.getPhysicalHeight()), h = Math.min(m.getPhysicalWidth(), m.getPhysicalHeight());
                if (w * h > pw * ph) { pw = w; ph = h; }
            }
            if (pw == 0) { Display.Mode m = d.getMode(); pw = Math.max(m.getPhysicalWidth(), m.getPhysicalHeight()); ph = Math.min(m.getPhysicalWidth(), m.getPhysicalHeight()); }
        }
        String q = store.quality();
        if ("auto".equals(q)) q = autoQuality(pw, ph);
        if ("4k".equals(q) && pw >= 3000) {
            requestW = pw;
            requestH = ph;
            requestFps = decoderCan(pw, ph, 60) ? 60 : 30;
        } else {
            requestW = Math.min(pw, 1920);
            requestH = Math.min(ph, 1080);
            requestFps = 60;
        }
    }

    private double density() {
        return computeDensity(requestW, store.textSize());
    }

    private void scheduleReconnect() {
        callbacks.setPhase(Phase.RECONNECTING);
        long delay = reconnectDelayMs(reconnectAttempt);
        reconnectAttempt++;
        main.postDelayed(() -> { if (started && phase == Phase.RECONNECTING) connect(); }, delay);
    }

    @Override public void onNeedsCode(String hostName) {
        HostConnection c = conn;
        main.post(() -> {
            if (!current(c)) return;
            callbacks.onNeedsCode(hostName);
            callbacks.setPhase(Phase.PAIRING);
        });
    }

    @Override public void onSessionConfig(int w, int h, int fps, String codec, String hostName,
                                          String audioCodec, int sampleRate, int channels, int frameMs,
                                          boolean workspace, double displayScale) {
        HostConnection c = conn;
        main.post(() -> {
            if (!current(c)) return;
            streamW = w;
            streamH = h;
            streamFps = fps;
            audio.configure(audioCodec, sampleRate, channels, frameMs);
            hostIsWorkspace = workspace;
            if (workspace) {
                int saved = store.workspaceScalePercent(host.id);
                if (saved > 0) {
                    currentScalePercent = SessionOverlay.nearestScalePreset(saved / 100.0);
                    if (!appliedSavedScale) {
                        appliedSavedScale = true;
                        if (displayScale <= 0 || Math.abs(displayScale - currentScalePercent / 100.0) > 0.02) {
                            c.sendDisplayScale(currentScalePercent / 100.0);
                        }
                    }
                } else if (displayScale > 0) {
                    currentScalePercent = SessionOverlay.nearestScalePreset(displayScale);
                }
            }
            L.i(TAG, "session " + w + "x" + h + "@" + fps + " " + codec
                    + (workspace ? " workspace scale=" + displayScale : " mirror")
                    + (audio.hostSupportsAudio() ? " + " + audioCodec + " " + sampleRate + "Hz/" + channels + "ch" : " (no audio)")
                    + " from " + hostName);
            boolean first = !everStreamed;
            everStreamed = true;
            reconnectAttempt = 0;
            host.name = hostName;
            if (c.hostID() != null) host.hostID = c.hostID();
            host.paired = true;
            host.lastUsed = System.currentTimeMillis();
            store.update(host);
            lastPongAt = SystemClock.uptimeMillis();
            callbacks.setPhase(Phase.STREAMING);
            callbacks.onLockState(false);
            audio.sync(true, store.soundEnabled());
            audio.syncRemoteMute(c, store.soundEnabled());
            requestKeyframe(true);
            callbacks.onStreamingStarted(hostName, first);
        });
    }

    @Override public void onVideo(VideoPacket packet) {
        VideoDecoder d = callbacks.decoder();
        if (d != null) d.submit(packet);
    }

    @Override public void onAudio(AudioPacket packet) {
        audio.submit(packet);
    }

    @Override public void onTextFocus(boolean focused) {
        main.post(() -> callbacks.onTextFocus(focused));
    }

    @Override public void onLockState(boolean locked) {
        HostConnection c = conn;
        main.post(() -> {
            if (!current(c)) return;
            L.i(TAG, "host lock state=" + locked);
            callbacks.onLockState(locked);
        });
    }

    @Override public void onDisplayScale(double scale) {
        HostConnection c = conn;
        main.post(() -> {
            if (!current(c)) return;
            L.i(TAG, "host applied workspace scale=" + scale);
            callbacks.onDisplayScaleApplied();
        });
    }

    @Override public void onAppList(List<HostConnection.OpenApp> apps) {
        HostConnection c = conn;
        main.post(() -> {
            if (!current(c)) return;
            callbacks.onAppList(apps);
        });
    }

    @Override public void onInstalledApps(List<HostConnection.InstalledApp> apps) {
        HostConnection c = conn;
        main.post(() -> {
            if (!current(c)) return;
            callbacks.onInstalledApps(apps);
        });
    }

    @Override public void onPong(long rtt) {
        main.post(() -> {
            rttMicros = rtt;
            lastPongAt = SystemClock.uptimeMillis();
        });
    }

    @Override public void onClosed(String reason, boolean wasStreaming) {
        HostConnection c = conn;
        main.post(() -> {
            if (!current(c)) return;
            conn = null;
            audio.stop();
            callbacks.onLockState(false);
            callbacks.onConnectionDropped();
            if (!started) return;
            L.i(TAG, "closed: " + reason + " (was streaming " + wasStreaming + ")");
            if (shouldReconnect(reason, wasStreaming, everStreamed, phase, reconnectAttempt)) {
                scheduleReconnect();
            } else {
                callbacks.onClosedToFail(reason != null ? reason : "Se cerró la conexión con " + host.name + ".");
            }
        });
    }

    public static String autoQuality(int pw, int ph) {
        return pw >= 3000 && decoderCan(pw, ph, 30) ? "4k" : "1080";
    }

    static boolean decoderCan(int w, int h, int fps) {
        try {
            for (MediaCodecInfo info : new MediaCodecList(MediaCodecList.REGULAR_CODECS).getCodecInfos()) {
                if (info.isEncoder()) continue;
                String n = info.getName().toLowerCase(Locale.ROOT);
                if (n.contains("secure") || n.startsWith("c2.android") || n.startsWith("omx.google")) continue;
                for (String t : info.getSupportedTypes()) {
                    if (!t.equalsIgnoreCase("video/avc")) continue;
                    MediaCodecInfo.VideoCapabilities v = info.getCapabilitiesForType(t).getVideoCapabilities();
                    if (v != null && v.areSizeAndRateSupported(w, h, fps)) return true;
                }
            }
        } catch (Exception ignored) {
        }
        return false;
    }

    public static double computeDensity(int requestW, int textSize) {
        return Math.max(1.0, Math.min(3.0, requestW / (double) textSize));
    }

    public static long reconnectDelayMs(int attempt) {
        long[] delays = {300, 1000, 2000, 3000, 5000};
        return delays[Math.min(Math.max(0, attempt), delays.length - 1)];
    }

    public static boolean shouldReconnect(String reason, boolean wasStreaming, boolean everStreamed,
                                          Phase phase, int reconnectAttempt) {
        if (reconnectAttempt >= 40) return false;
        if (reason == null) return wasStreaming || everStreamed || phase == Phase.RECONNECTING;
        return phase == Phase.RECONNECTING
                && !reason.contains("código")
                && !reason.contains("identidad")
                && !reason.contains("bloqueada")
                && !reason.contains("Demasiados");
    }

    public static int[] computeVideoFit(int rootW, int rootH, int streamW, int streamH) {
        float aspect = streamW / (float) streamH;
        int vw = rootW, vh = Math.round(rootW / aspect);
        if (vh > rootH) {
            vh = rootH;
            vw = Math.round(rootH * aspect);
        }
        return new int[]{vw, vh};
    }
}
