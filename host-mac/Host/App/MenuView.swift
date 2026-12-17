import SwiftUI
import AppKit
import ServiceManagement

struct MenuView: View {
    @ObservedObject var state: AppState
    private var controller: HostController { HostController.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let code = state.pairingCode { pairing(code) }
            if !state.screenRecordingOK || !state.accessibilityOK { permissions }
            agentSection
            Divider()
            devices
            Divider()
            mcpSection
            if !state.recentActions.isEmpty { recent }
            Divider()
            Toggle("Fit windows to the device screen", isOn: Binding(get: { state.autoFit },
                                                                      set: { controller.setAutoFit($0) }))
            Toggle("Show viewers the Mac's real screen", isOn: Binding(get: { state.mirrorRealScreen },
                                                                       set: { controller.setMirrorRealScreen($0) }))
            Toggle("Give agents their own display", isOn: Binding(get: { state.agentOwnDisplay },
                                                                   set: { controller.setAgentOwnDisplay($0) }))
            Toggle("Auto-pair my Tailscale devices", isOn: Binding(get: { state.trustTailnet },
                                                                   set: { controller.setTrustTailnet($0) }))
            HStack {
                Toggle("Open at login", isOn: Binding(get: { state.openAtLogin },
                                                      set: { controller.setOpenAtLogin($0) }))
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            if state.openAtLoginNeedsApproval {
                HStack {
                    Text("Approve in System Settings → Login Items.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Open…") { SMAppService.openSystemSettingsLoginItems() }
                        .buttonStyle(.borderless)
                }
            }
            if let loginError = state.openAtLoginError {
                Text(loginError).font(.caption2).foregroundStyle(.red)
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private var header: some View {
        HStack {
            Image(systemName: "eye.circle.fill").font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading) {
                Text("Atalaya").font(.headline)
                Text(statusLine)
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func pairing(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Pair \(state.pairingDevice ?? "device")").font(.subheadline)
            Text("\(code.prefix(3)) \(code.suffix(3))")
                .font(.system(size: 34, weight: .semibold, design: .monospaced))
            Text("Enter this code on the device.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.15)))
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Permissions needed").font(.subheadline)
            if !state.screenRecordingOK {
                Button("Allow Screen Recording…") {
                    Permissions.requestScreenRecording()
                    open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
                }
            }
            if !state.accessibilityOK {
                Button("Allow Accessibility (input)…") {
                    Permissions.requestAccessibility()
                    open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                }
            }
        }
    }

    private var agentSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if state.agent.controlling {
                Text(state.agent.paused ? "\(state.agent.agentName ?? "Agent") is paused"
                                        : "\(state.agent.agentName ?? "Agent") is working")
                    .font(.subheadline)
                if let reason = state.agent.reason {
                    Text(reason).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    if state.agent.paused {
                        Button("Resume") { controller.arbiter.resume() }
                    } else {
                        Button("Pause") { controller.arbiter.pause() }
                    }
                    Button("Take back control") { controller.arbiter.release() }
                }
            } else {
                Text("No agent in control").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var devices: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Paired devices").font(.subheadline)
            if state.pairedDevices.isEmpty {
                Text("None yet").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(state.pairedDevices) { d in
                HStack {
                    Text(d.name)
                    Text(d.fingerprint).font(.caption.monospaced()).foregroundStyle(.secondary)
                    Spacer()
                    Button("Forget") { controller.pairing.remove(d) }.buttonStyle(.borderless)
                }
            }
            if state.pairingLocked {
                Button("Unlock pairing") { controller.pairing.unlock() }
            }
        }
    }

    private var mcpSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Agents (MCP)").font(.subheadline)
            Text(state.mcpURL).font(.caption.monospaced()).textSelection(.enabled)
            HStack {
                Button("Copy Claude Code command") { copy(state.mcpCommand) }
                Button("Open log") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: controller.log.path))
                }
            }
        }
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Recent agent actions").font(.subheadline)
            ForEach(Array(state.recentActions.suffix(6).enumerated()), id: \.offset) { _, line in
                Text(line).font(.caption2.monospaced()).lineLimit(1).truncationMode(.tail)
            }
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    private func open(_ url: String) {
        if let u = URL(string: url) { NSWorkspace.shared.open(u) }
    }

    private var statusLine: String {
        guard let name = state.viewerName else {
            return "Waiting for a device on port 47700"
        }
        if let mode = state.viewerMode {
            return "Connected: \(name) (\(mode))"
        }
        return "Connected: \(name)"
    }
}
