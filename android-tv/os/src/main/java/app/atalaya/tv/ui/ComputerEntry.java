package app.atalaya.tv.ui;

import android.content.Intent;

import java.util.List;
import java.util.Locale;
import java.util.Map;

import app.atalaya.tv.net.Discovery;
import app.atalaya.tv.net.HostProbe;
import app.atalaya.tv.net.HostStore;

/**
 * View-model entry for one computer card on the Home screen, plus pure endpoint/mode/OS detection helpers.
 */
public final class ComputerEntry {
    public enum ModeKind { WORKSPACE, MIRROR, BOTH, UNKNOWN }

    /** Optional in-memory Intent overrides for isolated testing (never persisted). */
    public static final class EndpointOverrides {
        public final String pcAddr;
        public final String macAddr;
        public final int linuxPort;
        public final int linuxWorkspacePort;
        public final int windowsPort;
        public final int macPort;

        public EndpointOverrides(String pcAddr, String macAddr, int linuxPort,
                                 int linuxWorkspacePort, int windowsPort, int macPort) {
            this.pcAddr = pcAddr;
            this.macAddr = macAddr;
            this.linuxPort = linuxPort;
            this.linuxWorkspacePort = linuxWorkspacePort;
            this.windowsPort = windowsPort;
            this.macPort = macPort;
        }

        public static EndpointOverrides fromIntent(Intent intent) {
            if (intent == null) return new EndpointOverrides(null, null, 0, 0, 0, 0);
            return new EndpointOverrides(
                    emptyToNull(intent.getStringExtra("pc_addr")),
                    emptyToNull(intent.getStringExtra("mac_addr")),
                    intent.getIntExtra("linux_port", 0),
                    intent.getIntExtra("linux_workspace_port", 0),
                    intent.getIntExtra("windows_port", 0),
                    intent.getIntExtra("mac_port", 0)
            );
        }

        private static String emptyToNull(String s) {
            return s == null || s.trim().isEmpty() ? null : s.trim();
        }

        public String effectiveAddress(HostStore.FixedComputer fc) {
            if (fc.system == HostStore.SystemKind.MAC && macAddr != null) return macAddr;
            if ((fc.system == HostStore.SystemKind.LINUX || fc.system == HostStore.SystemKind.WINDOWS) && pcAddr != null) {
                return pcAddr;
            }
            return fc.address;
        }

        public int effectiveMirrorPort(HostStore.FixedComputer fc) {
            if (fc.system == HostStore.SystemKind.LINUX && linuxPort > 0) return linuxPort;
            if (fc.system == HostStore.SystemKind.WINDOWS && windowsPort > 0) return windowsPort;
            if (fc.system == HostStore.SystemKind.MAC && macPort > 0) return macPort;
            return fc.mirrorPort;
        }

        public int effectiveWorkspacePort(HostStore.FixedComputer fc) {
            if (fc.system == HostStore.SystemKind.LINUX && linuxWorkspacePort > 0) return linuxWorkspacePort;
            return fc.workspacePort;
        }

        public boolean matchesFixedEndpoint(String address, int port) {
            for (HostStore.FixedComputer fc : HostStore.fixedComputers()) {
                if (!effectiveAddress(fc).equalsIgnoreCase(address)) continue;
                if (port == effectiveMirrorPort(fc)
                        || (effectiveWorkspacePort(fc) > 0 && port == effectiveWorkspacePort(fc))) {
                    return true;
                }
            }
            return false;
        }
    }

    public HostStore.FixedComputer fixed;
    public String savedId, focusKey, name, address;
    public int port, workspacePort;
    public boolean online, mirrorOnline, workspaceOnline, paired, saved;
    public HostStore.SystemKind system = HostStore.SystemKind.UNKNOWN;
    public HostStore.SystemKind otherOsActive = HostStore.SystemKind.UNKNOWN;

    public static ModeKind inferMode(ComputerEntry e) {
        if (e.fixed != null && e.fixed.hasWorkspace()) {
            if (e.online) {
                if (e.workspaceOnline && e.mirrorOnline) return ModeKind.BOTH;
                if (e.workspaceOnline) return ModeKind.WORKSPACE;
                if (e.mirrorOnline) return ModeKind.MIRROR;
            }
            return ModeKind.BOTH;
        }
        String n = e.name == null ? "" : e.name.toLowerCase(Locale.ROOT);
        if (n.contains("espacio") || n.contains("workspace") || n.contains("virtual") || n.contains("escritorio")) {
            return ModeKind.WORKSPACE;
        }
        if (n.contains("espejo") || n.contains("mirror")) return ModeKind.MIRROR;
        if (e.system != HostStore.SystemKind.UNKNOWN) return ModeKind.MIRROR;
        return ModeKind.UNKNOWN;
    }

    /** Detects which OS is currently running on a shared IP (e.g. dual-boot PC at .185). */
    public static HostStore.SystemKind detectActiveOsOnIp(String addr, int mirrorPort, int wsPort,
                                                          Map<String, Discovery.Found> found,
                                                          Map<String, HostProbe.Status> probeResults) {
        boolean anyReachable = isReachable(probeResults, addr, mirrorPort) || isReachable(probeResults, addr, wsPort);
        if (!anyReachable) return HostStore.SystemKind.UNKNOWN;

        if (found != null) {
            for (Discovery.Found f : found.values()) {
                if (!f.address.equalsIgnoreCase(addr)) continue;
                if (f.port == mirrorPort || (wsPort > 0 && f.port == wsPort)) {
                    HostStore.SystemKind os = HostStore.inferSystem(f.name);
                    if (os != HostStore.SystemKind.UNKNOWN) return os;
                }
            }
        }
        if (wsPort > 0 && isReachable(probeResults, addr, wsPort)) {
            return HostStore.SystemKind.LINUX;
        }
        HostStore.SystemKind fromHello = HostStore.inferSystem(helloName(probeResults, addr, mirrorPort));
        if (fromHello != HostStore.SystemKind.UNKNOWN) return fromHello;
        return HostStore.inferSystem(helloName(probeResults, addr, wsPort));
    }

    public static boolean isReachable(Map<String, HostProbe.Status> probeResults, String address, int port) {
        if (port <= 0 || probeResults == null) return false;
        HostProbe.Status st = probeResults.get(HostProbe.key(address, port));
        return st != null && st.reachable;
    }

    public static String helloName(Map<String, HostProbe.Status> probeResults, String address, int port) {
        if (port <= 0 || probeResults == null) return "";
        HostProbe.Status st = probeResults.get(HostProbe.key(address, port));
        return st == null ? "" : st.helloHostName;
    }

    public static String signature(List<ComputerEntry> list, boolean initialProbeDone, boolean darkSky) {
        StringBuilder sb = new StringBuilder();
        sb.append(initialProbeDone ? '1' : '0').append('|').append(darkSky ? 'D' : 'L');
        for (ComputerEntry e : list) {
            sb.append('|').append(e.focusKey).append(':').append(e.name)
                    .append(':').append(e.address).append(':').append(e.port).append(':').append(e.workspacePort)
                    .append(':').append(e.online ? 1 : 0)
                    .append(':').append(e.mirrorOnline ? 1 : 0)
                    .append(':').append(e.workspaceOnline ? 1 : 0)
                    .append(':').append(e.paired ? 1 : 0)
                    .append(':').append(e.saved ? 1 : 0)
                    .append(':').append(e.system.name())
                    .append(':').append(e.otherOsActive.name());
        }
        return sb.toString();
    }
}
