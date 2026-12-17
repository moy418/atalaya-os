package app.atalaya.tv.net;

import app.atalaya.tv.L;
import android.content.Context;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.net.wifi.WifiManager;
import android.os.Handler;
import android.os.Looper;

import java.net.Inet4Address;
import java.net.InetAddress;
import java.util.ArrayDeque;
import java.util.LinkedHashMap;
import java.util.Map;

import app.atalaya.tv.proto.Proto;

/** Finds Atalaya hosts on the local network (Bonjour/NSD `_atalaya._tcp`). Callbacks on the main thread. */
public final class Discovery {
    private static final String TAG = "AtalayaNsd";

    public static final class Found {
        public final String name, address;
        public final int port;
        Found(String name, String address, int port) { this.name = name; this.address = address; this.port = port; }
    }

    public interface Listener { void onHostsChanged(Map<String, Found> hosts); }

    private final NsdManager nsd;
    private final WifiManager.MulticastLock lock;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Listener listener;
    private final Map<String, Found> found = new LinkedHashMap<>();
    private final ArrayDeque<NsdServiceInfo> toResolve = new ArrayDeque<>();
    private boolean resolving;
    private NsdManager.DiscoveryListener discovery;

    public Discovery(Context c, Listener l) {
        nsd = (NsdManager) c.getApplicationContext().getSystemService(Context.NSD_SERVICE);
        WifiManager wifi = (WifiManager) c.getApplicationContext().getSystemService(Context.WIFI_SERVICE);
        lock = wifi == null ? null : wifi.createMulticastLock("atalaya-nsd");
        listener = l;
    }

    public void start() {
        if (discovery != null || nsd == null) return;
        try { if (lock != null) { lock.setReferenceCounted(false); lock.acquire(); } } catch (Exception ignored) {}
        discovery = new NsdManager.DiscoveryListener() {
            @Override public void onStartDiscoveryFailed(String type, int code) { L.w(TAG, "start failed " + code); }
            @Override public void onStopDiscoveryFailed(String type, int code) {}
            @Override public void onDiscoveryStarted(String type) { L.i(TAG, "browsing " + type); }
            @Override public void onDiscoveryStopped(String type) {}

            @Override public void onServiceFound(NsdServiceInfo info) {
                main.post(() -> { toResolve.add(info); resolveNext(); });
            }

            @Override public void onServiceLost(NsdServiceInfo info) {
                main.post(() -> {
                    if (found.remove(info.getServiceName()) != null) listener.onHostsChanged(new LinkedHashMap<>(found));
                });
            }
        };
        try {
            nsd.discoverServices(Proto.SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, discovery);
        } catch (Exception e) {
            L.w(TAG, "discover failed", e);
            discovery = null;
        }
    }

    public void stop() {
        if (discovery != null) {
            try { nsd.stopServiceDiscovery(discovery); } catch (Exception ignored) {}
            discovery = null;
        }
        toResolve.clear();
        try { if (lock != null && lock.isHeld()) lock.release(); } catch (Exception ignored) {}
    }

    /** Older NsdManager resolves one service at a time. */
    private void resolveNext() {
        if (resolving || toResolve.isEmpty() || discovery == null) return;
        resolving = true;
        NsdServiceInfo info = toResolve.poll();
        try {
            //noinspection deprecation
            nsd.resolveService(info, new NsdManager.ResolveListener() {
                @Override public void onResolveFailed(NsdServiceInfo i, int code) {
                    main.post(() -> {
                        resolving = false;
                        if (code == NsdManager.FAILURE_ALREADY_ACTIVE) main.postDelayed(() -> { toResolve.add(i); resolveNext(); }, 300);
                        resolveNext();
                    });
                }

                @Override public void onServiceResolved(NsdServiceInfo i) {
                    //noinspection deprecation
                    InetAddress a = i.getHost();
                    main.post(() -> {
                        resolving = false;
                        if (a != null && discovery != null) {
                            String addr = a.getHostAddress();
                            if (a instanceof Inet4Address || !found.containsKey(i.getServiceName())) {
                                found.put(i.getServiceName(), new Found(i.getServiceName(), addr, i.getPort()));
                                listener.onHostsChanged(new LinkedHashMap<>(found));
                            }
                        }
                        resolveNext();
                    });
                }
            });
        } catch (Exception e) {
            resolving = false;
            L.w(TAG, "resolve failed", e);
        }
    }
}
