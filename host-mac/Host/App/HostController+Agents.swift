import AppKit
import ServiceManagement
import UserNotifications
import AtalayaKit

/// Agentes de IA: su propia pantalla, observar al agente, permisos y cambios de estado.
extension HostController {
    // MARK: Agent display

    /// Called once an agent is granted control: gives it a display of its own and waits until macOS has it.
    func prepareAgentDisplay() async {
        guard agentOwnDisplayEnabled else { return }
        await MainActor.run {
            guard self.agentDisplay == nil else { return }
            let d = WorkspaceDisplay(name: "Atalaya Agent", serial: 2)
            if d.create(pixelWidth: 2880, pixelHeight: 1800, refreshRate: 60) {
                self.agentDisplay = d
            }
        }
        for _ in 0..<20 {
            if let a = agentDisplay, a.isActive, a.bounds.width > 0 { break }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        hostLog("[Agent] own display \(agentDisplay?.displayID ?? 0) bounds \(agentDisplay?.bounds ?? .zero)")
        agentStateChanged(arbiter.state)
    }

    func decorated(_ s: AgentState) -> AgentState {
        var out = s
        out.hasOwnDisplay = s.controlling && (agentDisplay?.isActive ?? false)
        return out
    }

    /// The viewer asked to look at the agent's display, or to go back to its own.
    func viewerWatch(_ session: HostSession, agent: Bool) {
        guard session === viewer else { return }
        if agent, let a = agentDisplay, a.isActive {
            watchingAgent = true
            let fps = min(viewerFPS, 60)
            let captureAudio = session.audioNegotiated && session.audioEnabled
            // Scaled down from the display's 2880x1800 so it stays light on the phone.
            let config = SessionConfig(
                pixelWidth: 1920,
                pixelHeight: 1200,
                fps: fps,
                codec: .h264,
                agentDisplay: true,
                audioCodec: session.audioNegotiated ? "opus" : nil,
                audioSampleRate: session.audioNegotiated ? AudioFormat.sampleRate : nil,
                audioChannels: session.audioNegotiated ? AudioFormat.channels : nil,
                audioFrameMs: session.audioNegotiated ? AudioFormat.frameMs : nil,
                micInput: MicSink.available
            )
            session.framed.send(.sessionConfig, json: config)
            Task {
                do {
                    try await self.streamer.start(displayID: a.displayID, width: 1920, height: 1200, fps: fps,
                                                  codec: .h264, captureAudio: captureAudio)
                } catch {
                    hostLog("[Host] agent display capture failed: \(error)")
                }
            }
        } else {
            watchingAgent = false
            configureStream(for: session, pixelWidth: viewerPixelSize.width, pixelHeight: viewerPixelSize.height,
                            sendAgentState: false)
        }
    }

    func setAgentOwnDisplay(_ on: Bool) {
        agentOwnDisplayEnabled = on
        UserDefaults.standard.set(on, forKey: "agentOwnDisplay")
        state.agentOwnDisplay = on
    }


    // MARK: Agents

    func askPermission(_ request: AgentRequest) {
        if let viewer {
            viewer.framed.send(.agentRequest, json: request)
            return
        }
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "\(request.agentName) \(request.reason.hasPrefix("wants") ? request.reason : "wants control of the workspace display")"
            alert.informativeText = request.reason.hasPrefix("wants") ? "" : "Reason: \(request.reason)"
            alert.addButton(withTitle: "Allow")
            alert.addButton(withTitle: "Don't Allow")
            let response = alert.runModal()
            self.arbiter.resolve(id: request.id, allow: response == .alertFirstButtonReturn)
        }
    }

    func agentStateChanged(_ raw: AgentState) {
        DispatchQueue.main.async {
            if !raw.controlling, let old = self.agentDisplay {
                // Control is back with the person: the agent's display goes away, its windows return.
                self.agentDisplay = nil
                old.destroy()
                if self.watchingAgent, let viewer = self.viewer {
                    self.viewerWatch(viewer, agent: false)
                }
                self.watchingAgent = false
            }
            let s = self.decorated(raw)
            self.viewer?.framed.send(.agentState, json: s)
            self.state.agent = s
            if s.controlling {
                self.overlay.show(on: self.agentTarget.screen, paused: s.paused)
            } else {
                self.overlay.hide()
            }
        }
    }
}
