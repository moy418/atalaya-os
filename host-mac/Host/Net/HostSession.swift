import Foundation
import Network
import CryptoKit
import AppKit
import AtalayaKit

/// One viewer connection: handshake, pairing (with Tailscale auto-trust), then routing of video, audio, input, and agents.
final class HostSession {
    private enum Phase { case awaitingHello, checkingTrust, awaitingAuth, streaming, ended }

    let framed: FramedConnection
    private weak var server: HostServer?
    private weak var controller: HostController?
    private var phase = Phase.awaitingHello

    private var hello: Hello?
    private var transcript = Data()
    private var pairingCode: String?
    private(set) var deviceName = "iPhone"

    var workspace = true
    var viewerKind = "phone"
    var audioNegotiated = false
    var audioEnabled = false

    init(connection: NWConnection, server: HostServer, controller: HostController) {
        self.server = server
        self.controller = controller
        framed = FramedConnection(connection: connection, queue: server.queue)
    }

    func start() {
        framed.onFrame = { [weak self] type, payload in self?.handle(type, payload) }
        framed.onClose = { [weak self] error in self?.closed(error) }
        framed.onDecryptFailure = { [weak self] in self?.decryptFailed() }
        framed.onVideoCongested = { [weak self] in self?.controller?.streamer.requestKeyframe() }
        framed.start()
    }

    func end(reason: String) {
        hostLog("[Session] ending \(deviceName): \(reason)")
        framed.close()
    }

    // MARK: Handshake

    private func handle(_ type: MessageType, _ payload: Data) {
        do {
            switch (phase, type) {
            case (.awaitingHello, .hello):
                try handleHello(try Wire.decode(Hello.self, payload))
            case (.awaitingAuth, .auth):
                try handleAuth(try Wire.decode(Auth.self, payload))
            case (.streaming, _):
                try handleStreaming(type, payload)
            default:
                hostLog("[Session] unexpected \(type) in \(phase)")
                framed.close()
            }
        } catch {
            hostLog("[Session] bad \(type): \(error)")
            framed.close()
        }
    }

    private func handleHello(_ h: Hello) throws {
        guard let controller else { return }
        guard h.version == atalayaProtocolVersion else {
            fail("This Mac runs protocol \(atalayaProtocolVersion), the device runs \(h.version). Update both apps.")
            return
        }
        guard h.ephemeralKey.count == 32, h.identityKey.count == 32 else {
            fail("Bad keys.")
            return
        }
        hello = h
        deviceName = h.deviceName

        let alreadyPaired = controller.pairing.isPaired(h.identityKey)
        if !alreadyPaired,
           HouseholdKey.verifyHello(proof: h.householdProof, ephemeralKey: h.ephemeralKey, identityKey: h.identityKey) {
            controller.pairing.add(h.identityKey, name: h.deviceName)
            hostLog("[Session] paired \(h.deviceName) without a code: carries the household key")
            completeHello(h, trustedTailscaleDevice: nil)
            return
        }
        if !alreadyPaired,
           controller.trustTailnetEnabled,
           let peerIP = TailscaleTrust.peerIP(from: framed.connection),
           TailscaleTrust.isTailscaleAddress(peerIP) {
            phase = .checkingTrust
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let tsName = TailscaleTrust.sameOwner(ip: peerIP)
                self?.framed.queue.async {
                    guard let self, self.phase == .checkingTrust else { return }
                    self.completeHello(h, trustedTailscaleDevice: tsName)
                }
            }
            return
        }

        completeHello(h, trustedTailscaleDevice: nil)
    }

    private func completeHello(_ h: Hello, trustedTailscaleDevice: String?) {
        guard let server, let controller else { return }
        var needsCode = !controller.pairing.isPaired(h.identityKey)
        if needsCode, let tsName = trustedTailscaleDevice {
            controller.pairing.add(h.identityKey, name: h.deviceName)
            needsCode = false
            hostLog("[Session] paired \(h.deviceName) without a code: owner's Tailscale device \(tsName)")
        }

        if needsCode, let reason = controller.pairing.pairingBlockedReason() {
            fail(reason)
            return
        }

        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        transcript = Handshake.transcript(clientEphemeral: h.ephemeralKey,
                                          serverEphemeral: ephemeral.publicKey.rawRepresentation,
                                          clientIdentity: h.identityKey,
                                          serverIdentity: server.identity.publicKey)
        if needsCode {
            let code = controller.codeFor(identityKey: h.identityKey)
            pairingCode = code
            controller.showPairingCode(code, deviceName: h.deviceName)
        }
        let ack = HelloAck(hostName: server.displayName,
                           hostID: server.hostID,
                           ephemeralKey: ephemeral.publicKey.rawRepresentation,
                           identityKey: server.identity.publicKey,
                           signature: server.identity.sign(transcript),
                           needsCode: needsCode)
        framed.send(.helloAck, json: ack)
        do {
            framed.channel = try Handshake.channel(ephemeral: ephemeral, peerEphemeral: h.ephemeralKey,
                                                   transcript: transcript, code: pairingCode, isServer: true)
            phase = .awaitingAuth
        } catch {
            fail("Handshake failed.")
        }
    }

    private func handleAuth(_ auth: Auth) throws {
        guard let hello, let controller, let server else { return }
        guard Identity.verify(signature: auth.signature, data: transcript, publicKey: hello.identityKey) else {
            fail("The device's identity could not be verified.")
            return
        }
        if pairingCode != nil {
            controller.pairing.add(hello.identityKey, name: hello.deviceName)
            controller.hidePairingCode()
        }
        phase = .streaming
        server.didAuthenticate(self)
        controller.viewerConnected(self, hello: hello)
    }

    /// A wrong pairing code makes the auth message undecryptable.
    private func decryptFailed() {
        if phase == .awaitingAuth, pairingCode != nil {
            controller?.pairing.recordFailure()
            controller?.hidePairingCode()
            fail("Wrong code.")
        } else {
            framed.close()
        }
    }

    private func fail(_ reason: String) {
        hostLog("[Session] refusing \(deviceName): \(reason)")
        framed.sendFinal(.authFailed, Wire.encode(AuthFailed(reason: reason))) { [weak self] in
            self?.framed.close()
        }
    }

    // MARK: Session

    private func handleStreaming(_ type: MessageType, _ payload: Data) throws {
        guard let controller else { return }
        switch type {
        case .input:
            let event = try Wire.decode(InputEvent.self, payload)
            controller.viewerInput(event)
        case .screenSize:
            let size = try Wire.decode(ScreenSize.self, payload)
            controller.viewerResized(self, size: size)
        case .displayScale:
            let ds = try Wire.decode(DisplayScale.self, payload)
            controller.viewerSetDisplayScale(self, scale: ds.scale)
        case .systemAction:
            let sa = try Wire.decode(SystemAction.self, payload)
            controller.viewerSystemAction(self, action: sa.action)
        case .audioControl:
            let ctrl = try Wire.decode(AudioControl.self, payload)
            controller.viewerSetAudioEnabled(self, enabled: ctrl.enabled)
        case .micAudio:
            guard controller.viewer === self else { return }
            controller.micSink.enqueue(try AudioPacket(decoding: payload))
        case .appListRequest:
            DispatchQueue.main.async { [weak self] in
                guard let self, let controller = self.controller else { return }
                self.framed.send(.appList, json: controller.appList())
            }
        case .agentSetup:
            // Puts the "claude mcp add ..." command on the Mac's clipboard, ready to paste in Terminal.
            DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(controller.mcp.claudeCodeCommand, forType: .string)
            }
        case .releaseControl:
            controller.arbiter.release()
        case .watch:
            let w = try Wire.decode(Watch.self, payload)
            DispatchQueue.main.async { controller.viewerWatch(self, agent: w.agent) }
        case .installedAppsRequest:
            DispatchQueue.main.async { [weak self] in
                guard let self, let controller = self.controller else { return }
                self.framed.send(.installedApps, json: controller.installedApps())
            }
        case .launchApp:
            let l = try Wire.decode(LaunchApp.self, payload)
            DispatchQueue.main.async { controller.launchApp(path: l.path) }
        case .menuRequest:
            DispatchQueue.main.async { [weak self] in
                guard let self, let controller = self.controller else { return }
                self.framed.send(.menuBar, json: controller.menuBar())
            }
        case .menuPick:
            let pick = try Wire.decode(MenuPick.self, payload)
            DispatchQueue.main.async { controller.pickMenu(path: pick.path) }
        case .focusApp:
            let f = try Wire.decode(FocusApp.self, payload)
            DispatchQueue.main.async { controller.focusApp(pid: f.pid) }
        case .requestKeyframe:
            controller.streamer.requestKeyframe()
        case .clipboard:
            let clip = try Wire.decode(ClipboardPayload.self, payload)
            DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(clip.text, forType: .string)
            }
        case .clipboardRequest:
            DispatchQueue.main.async { [weak self] in
                let text = NSPasteboard.general.string(forType: .string) ?? ""
                self?.framed.send(.clipboard, json: ClipboardPayload(text: text))
            }
        case .agentDecision:
            let d = try Wire.decode(AgentDecision.self, payload)
            hostLog("[Agent] \(deviceName) answered \(d.allow ? "allow" : "deny")")
            controller.arbiter.resolve(id: d.id, allow: d.allow)
        case .pause:
            controller.arbiter.pause()
        case .resume:
            controller.arbiter.resume()
        case .ping:
            framed.send(.pong, payload)
        default:
            break
        }
    }

    private func closed(_ error: Error?) {
        phase = .ended
        if let code = pairingCode {
            controller?.hidePairingCode(matching: code)
        }
        if audioNegotiated {
            hostLog("[Session] \(deviceName) disconnected (video sent=\(framed.videoSent) dropped=\(framed.videoDropped); audio sent=\(framed.audioSent) dropped=\(framed.audioDropped))")
        }
        if let error { hostLog("[Session] \(deviceName) closed: \(error)") }
        server?.didEnd(self)
    }
}
