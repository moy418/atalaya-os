package app.atalaya.tv.net;

import android.os.Handler;
import android.os.Looper;

import org.bouncycastle.util.encoders.Base64;
import org.json.JSONArray;
import org.json.JSONObject;

import java.io.DataInputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.TimeUnit;

import app.atalaya.tv.L;
import app.atalaya.tv.proto.Crypto;
import app.atalaya.tv.proto.Proto;

/**
 * Periodically probes configured and discovered Atalaya ports over TCP without blocking the UI thread.
 * On shared-IP hosts (e.g. dual-boot Linux/Windows), performs a single plaintext HELLO/HELLO_ACK
 * when neither Bonjour nor the workspace port already identifies the running OS.
 */
public final class HostProbe {
    private static final String TAG = "AtalayaProbe";
    private static final int CONNECT_TIMEOUT_MS = 1200;
    private static final int HELLO_TIMEOUT_MS = 1500;
    private static final int INTERVAL_SEC = 5;
    private static final int MAX_ACK_BYTES = 65536;

    public static final class Target {
        public final String address;
        public final int port;
        public final boolean sharedIp;
        public final int peerWorkspacePort;

        public Target(String address, int port, boolean sharedIp, int peerWorkspacePort) {
            this.address = address;
            this.port = port;
            this.sharedIp = sharedIp;
            this.peerWorkspacePort = peerWorkspacePort;
        }

        public String key() { return HostProbe.key(address, port); }
    }

    public static final class Status {
        public final boolean reachable;
        public final String helloHostName;

        public Status(boolean reachable, String helloHostName) {
            this.reachable = reachable;
            this.helloHostName = helloHostName == null ? "" : helloHostName;
        }

        @Override public boolean equals(Object o) {
            if (this == o) return true;
            if (!(o instanceof Status)) return false;
            Status s = (Status) o;
            return reachable == s.reachable && Objects.equals(helloHostName, s.helloHostName);
        }

        @Override public int hashCode() {
            return Objects.hash(reachable, helloHostName);
        }
    }

    public interface Listener {
        void onProbeResult(Map<String, Status> results, boolean initialDone);
    }

    public static String key(String address, int port) {
        return address + ":" + port;
    }

    private final HostStore store;
    private final Listener listener;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ConcurrentHashMap<String, String> helloCache = new ConcurrentHashMap<>();

    private volatile List<Target> targets = Collections.emptyList();
    private volatile Map<String, HostStore.SystemKind> bonjourOsByIp = Collections.emptyMap();
    private volatile int generation;

    private ScheduledExecutorService scheduler;
    private ExecutorService workers;
    private ScheduledFuture<?> loopFuture;
    private Map<String, Status> lastPublished;
    private boolean initialDelivered;

    public HostProbe(HostStore store, Listener listener) {
        this.store = store;
        this.listener = listener;
    }

    public void setTargets(List<Target> list) {
        if (list == null || list.isEmpty()) {
            this.targets = Collections.emptyList();
            return;
        }
        Map<String, Target> dedup = new LinkedHashMap<>();
        for (Target t : list) {
            String k = t.key();
            Target prev = dedup.get(k);
            if (prev == null) {
                dedup.put(k, t);
            } else if (!prev.sharedIp && t.sharedIp) {
                dedup.put(k, t);
            }
        }
        this.targets = Collections.unmodifiableList(new ArrayList<>(dedup.values()));
    }

    public void setBonjourOsByIp(Map<String, HostStore.SystemKind> map) {
        if (map == null || map.isEmpty()) {
            this.bonjourOsByIp = Collections.emptyMap();
        } else {
            this.bonjourOsByIp = Collections.unmodifiableMap(new HashMap<>(map));
        }
    }

    public synchronized void start() {
        if (loopFuture != null) return;
        final int gen = ++generation;
        initialDelivered = false;
        lastPublished = null;
        scheduler = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread t = new Thread(r, "atalaya-probe-sched");
            t.setDaemon(true);
            return t;
        });
        workers = Executors.newFixedThreadPool(4, r -> {
            Thread t = new Thread(r, "atalaya-probe-io");
            t.setDaemon(true);
            return t;
        });
        loopFuture = scheduler.scheduleWithFixedDelay(() -> runRound(gen), 0, INTERVAL_SEC, TimeUnit.SECONDS);
    }

    public synchronized void stop() {
        generation++;
        if (loopFuture != null) {
            loopFuture.cancel(true);
            loopFuture = null;
        }
        if (scheduler != null) {
            scheduler.shutdownNow();
            scheduler = null;
        }
        if (workers != null) {
            workers.shutdownNow();
            workers = null;
        }
    }

    private void runRound(int gen) {
        if (gen != generation) return;
        List<Target> snapshot = targets;
        ExecutorService pool = workers;
        if (pool == null || pool.isShutdown()) return;

        Map<String, Future<Boolean>> futures = new LinkedHashMap<>();
        for (Target t : snapshot) {
            futures.put(t.key(), pool.submit(() -> probeTcp(t.address, t.port)));
        }

        Map<String, Boolean> reachableMap = new LinkedHashMap<>();
        for (Map.Entry<String, Future<Boolean>> entry : futures.entrySet()) {
            if (gen != generation) return;
            boolean ok = false;
            try {
                ok = entry.getValue().get();
            } catch (Exception ignored) {
            }
            reachableMap.put(entry.getKey(), ok);
            if (!ok) {
                helloCache.remove(entry.getKey());
            }
        }

        Map<String, HostStore.SystemKind> bonjourSnapshot = bonjourOsByIp;
        Map<String, Status> next = new LinkedHashMap<>();
        for (Target t : snapshot) {
            if (gen != generation) return;
            String k = t.key();
            boolean reachable = Boolean.TRUE.equals(reachableMap.get(k));
            String hostName = "";
            if (reachable && t.sharedIp) {
                HostStore.SystemKind bonjourOs = bonjourSnapshot.get(t.address);
                boolean peerWsReachable = t.peerWorkspacePort > 0
                        && Boolean.TRUE.equals(reachableMap.get(key(t.address, t.peerWorkspacePort)));
                if ((bonjourOs == null || bonjourOs == HostStore.SystemKind.UNKNOWN) && !peerWsReachable) {
                    hostName = helloCache.get(k);
                    if (hostName == null) {
                        hostName = queryHelloName(t.address, t.port);
                        if (!hostName.isEmpty()) {
                            helloCache.put(k, hostName);
                        }
                    }
                }
            }
            next.put(k, new Status(reachable, hostName));
        }

        if (gen != generation) return;
        final boolean isInitial = !initialDelivered;
        if (isInitial || !next.equals(lastPublished)) {
            lastPublished = next;
            initialDelivered = true;
            Map<String, Status> copy = Collections.unmodifiableMap(new LinkedHashMap<>(next));
            main.post(() -> {
                if (gen == generation) {
                    listener.onProbeResult(copy, true);
                }
            });
        }
    }

    private static boolean probeTcp(String address, int port) {
        try (Socket s = new Socket()) {
            s.connect(new InetSocketAddress(address, port), CONNECT_TIMEOUT_MS);
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    private String queryHelloName(String address, int port) {
        try (Socket s = new Socket()) {
            s.setTcpNoDelay(true);
            s.connect(new InetSocketAddress(address, port), CONNECT_TIMEOUT_MS);
            s.setSoTimeout(HELLO_TIMEOUT_MS);

            Crypto.Identity id = store.identity();
            Crypto.Ephemeral eph = new Crypto.Ephemeral();
            JSONObject hello = new JSONObject()
                    .put("version", Proto.VERSION)
                    .put("deviceName", HostStore.deviceName())
                    .put("ephemeralKey", Base64.toBase64String(eph.publicKey))
                    .put("identityKey", Base64.toBase64String(id.publicKey))
                    .put("screenPixelWidth", 1920)
                    .put("screenPixelHeight", 1080)
                    .put("maxFPS", 60)
                    .put("codecs", new JSONArray().put("h264"))
                    .put("density", 2.0)
                    .put("deviceKind", "tv");
            String proof = app.atalaya.tv.proto.Household.helloProof(eph.publicKey, id.publicKey);
            if (proof != null) hello.put("householdProof", proof);
            byte[] payload = hello.toString().getBytes(StandardCharsets.UTF_8);
            int n = payload.length;
            OutputStream out = s.getOutputStream();
            out.write(new byte[]{(byte) (n >>> 24), (byte) (n >>> 16), (byte) (n >>> 8), (byte) n, (byte) Proto.HELLO});
            out.write(payload);
            out.flush();

            DataInputStream in = new DataInputStream(s.getInputStream());
            byte[] hdr = new byte[5];
            in.readFully(hdr);
            int len = ((hdr[0] & 0xFF) << 24) | ((hdr[1] & 0xFF) << 16) | ((hdr[2] & 0xFF) << 8) | (hdr[3] & 0xFF);
            int type = hdr[4] & 0xFF;
            if (type == Proto.HELLO_ACK && len > 0 && len <= MAX_ACK_BYTES) {
                byte[] body = new byte[len];
                in.readFully(body);
                JSONObject ack = new JSONObject(new String(body, StandardCharsets.UTF_8));
                return ack.optString("hostName", "");
            }
        } catch (Exception e) {
            L.w(TAG, "hello probe failed for " + address + ":" + port + ": " + e.getMessage());
        }
        return "";
    }
}
