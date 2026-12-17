package app.atalaya.tv.ui;

import android.content.Context;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

import app.atalaya.tv.net.Discovery;
import app.atalaya.tv.net.HostProbe;
import app.atalaya.tv.net.HostStore;
import app.atalaya.tv.proto.Proto;

/**
 * Coordinates Bonjour service discovery and periodic TCP/HELLO probing to produce the merged
 * list of fixed computers, saved manual hosts, and newly discovered hosts.
 */
public final class HomeMonitor implements Discovery.Listener, HostProbe.Listener {
    public interface Listener {
        void onEntriesUpdated();
    }

    private final HostStore store;
    private final ComputerEntry.EndpointOverrides overrides;
    private final Listener listener;
    private final Discovery discovery;
    private final HostProbe probe;

    private Map<String, Discovery.Found> found = new LinkedHashMap<>();
    private Map<String, HostProbe.Status> probeResults = new LinkedHashMap<>();
    private boolean initialProbeDone;

    public HomeMonitor(Context context, HostStore store, ComputerEntry.EndpointOverrides overrides, Listener listener) {
        this.store = store;
        this.overrides = overrides;
        this.listener = listener;
        this.discovery = new Discovery(context, this);
        this.probe = new HostProbe(store, this);
    }

    public boolean isInitialProbeDone() {
        return initialProbeDone;
    }

    public void start() {
        syncProbeInputs();
        discovery.start();
        probe.start();
    }

    public void stop() {
        discovery.stop();
        probe.stop();
    }

    @Override public void onHostsChanged(Map<String, Discovery.Found> hosts) {
        found = hosts;
        syncProbeInputs();
        listener.onEntriesUpdated();
    }

    @Override public void onProbeResult(Map<String, HostProbe.Status> results, boolean initialDone) {
        probeResults = results;
        initialProbeDone = initialProbeDone || initialDone;
        syncProbeInputs();
        listener.onEntriesUpdated();
    }

    private void syncProbeInputs() {
        Map<String, HostStore.SystemKind> bonjourOs = new HashMap<>();
        for (Discovery.Found f : found.values()) {
            HostStore.SystemKind os = HostStore.inferSystem(f.name);
            if (os != HostStore.SystemKind.UNKNOWN) {
                bonjourOs.put(f.address, os);
            }
        }
        probe.setBonjourOsByIp(bonjourOs);

        List<HostProbe.Target> targets = new ArrayList<>();
        String linuxAddr = null;
        int linuxWsPort = 0;
        for (HostStore.FixedComputer fc : HostStore.fixedComputers()) {
            if (fc.system == HostStore.SystemKind.LINUX) {
                linuxAddr = overrides.effectiveAddress(fc);
                linuxWsPort = overrides.effectiveWorkspacePort(fc);
                break;
            }
        }

        for (HostStore.FixedComputer fc : HostStore.fixedComputers()) {
            String addr = overrides.effectiveAddress(fc);
            int mirror = overrides.effectiveMirrorPort(fc);
            int ws = overrides.effectiveWorkspacePort(fc);
            boolean shared = addr.equalsIgnoreCase(linuxAddr)
                    && (fc.system == HostStore.SystemKind.LINUX || fc.system == HostStore.SystemKind.WINDOWS);
            int peerWs = shared ? linuxWsPort : 0;
            targets.add(new HostProbe.Target(addr, mirror, shared, peerWs));
            if (ws > 0) {
                targets.add(new HostProbe.Target(addr, ws, false, 0));
            }
        }

        for (HostStore.Host h : store.hosts()) {
            if (h.fixedId != null || overrides.matchesFixedEndpoint(h.address, h.port)) continue;
            targets.add(new HostProbe.Target(h.address, h.port, false, 0));
        }
        for (Discovery.Found f : found.values()) {
            if (overrides.matchesFixedEndpoint(f.address, f.port)) continue;
            targets.add(new HostProbe.Target(f.address, f.port, false, 0));
        }
        probe.setTargets(targets);
    }

    public List<ComputerEntry> entries() {
        List<ComputerEntry> list = new ArrayList<>();

        String sharedPcAddr = null;
        int sharedLinuxMirror = Proto.DEFAULT_PORT;
        int sharedLinuxWs = HostStore.WORKSPACE_PORT;
        for (HostStore.FixedComputer fc : HostStore.fixedComputers()) {
            if (fc.system == HostStore.SystemKind.LINUX) {
                sharedPcAddr = overrides.effectiveAddress(fc);
                sharedLinuxMirror = overrides.effectiveMirrorPort(fc);
                sharedLinuxWs = overrides.effectiveWorkspacePort(fc);
                break;
            }
        }
        HostStore.SystemKind activePcOs = sharedPcAddr == null
                ? HostStore.SystemKind.UNKNOWN
                : ComputerEntry.detectActiveOsOnIp(sharedPcAddr, sharedLinuxMirror, sharedLinuxWs, found, probeResults);

        for (HostStore.FixedComputer fc : HostStore.fixedComputers()) {
            ComputerEntry e = new ComputerEntry();
            e.fixed = fc;
            e.focusKey = fc.id;
            e.name = fc.name;
            e.system = fc.system;
            e.address = overrides.effectiveAddress(fc);
            e.port = overrides.effectiveMirrorPort(fc);
            e.workspacePort = overrides.effectiveWorkspacePort(fc);
            e.paired = store.isFixedPaired(fc, e.address);
            e.saved = e.paired
                    || store.findForFixed(fc, e.address, e.port) != null
                    || (e.workspacePort > 0 && store.findForFixed(fc, e.address, e.workspacePort) != null);

            boolean mUp = ComputerEntry.isReachable(probeResults, e.address, e.port);
            boolean wUp = e.workspacePort > 0 && ComputerEntry.isReachable(probeResults, e.address, e.workspacePort);

            if (fc.system == HostStore.SystemKind.LINUX || fc.system == HostStore.SystemKind.WINDOWS) {
                if (activePcOs != HostStore.SystemKind.UNKNOWN && activePcOs != fc.system) {
                    e.online = false;
                    e.mirrorOnline = false;
                    e.workspaceOnline = false;
                    e.otherOsActive = activePcOs;
                } else {
                    e.mirrorOnline = mUp;
                    e.workspaceOnline = wUp;
                    e.online = mUp || wUp;
                }
            } else {
                e.mirrorOnline = mUp;
                e.online = mUp;
            }
            list.add(e);
        }

        // Saved manual hosts that are not one of the 3 fixed computers
        List<HostStore.Host> saved = store.hosts();
        Set<String> matchedFound = new HashSet<>();
        for (HostStore.Host h : saved) {
            if (h.fixedId != null || overrides.matchesFixedEndpoint(h.address, h.port)) continue;
            ComputerEntry e = new ComputerEntry();
            e.savedId = h.id;
            e.focusKey = h.address + ":" + h.port;
            e.name = h.name;
            e.address = h.address;
            e.port = h.port;
            e.paired = h.paired;
            e.saved = true;
            e.online = ComputerEntry.isReachable(probeResults, h.address, h.port);
            for (Discovery.Found f : found.values()) {
                if (f.address.equals(h.address) && f.port == h.port) {
                    matchedFound.add(f.name);
                    e.name = f.name;
                }
            }
            e.system = HostStore.inferSystem(e.name);
            e.mirrorOnline = e.online;
            list.add(e);
        }

        // Other discovered Bonjour hosts not matching fixed computers or already-listed saved hosts
        for (Discovery.Found f : found.values()) {
            if (overrides.matchesFixedEndpoint(f.address, f.port) || matchedFound.contains(f.name)) continue;
            ComputerEntry e = new ComputerEntry();
            e.focusKey = f.address + ":" + f.port;
            e.name = f.name;
            e.address = f.address;
            e.port = f.port;
            e.online = ComputerEntry.isReachable(probeResults, f.address, f.port);
            e.mirrorOnline = e.online;
            e.system = HostStore.inferSystem(e.name);
            list.add(e);
        }
        return list;
    }
}
