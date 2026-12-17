import Foundation
import Network
import CryptoKit
import UIKit
import AtalayaKit

/// The viewer side of the protocol: handshake, pairing code, then video in / input out.
final class ViewerConnection {
    enum Event {
        case needsCode(hostName: String)
        case config(SessionConfig, hostName: String)
        case agentState(AgentState)
        case agentRequest(AgentRequest)
        case clipboard(String)
        case appList([RemoteApp])
        case menuBar(RemoteMenuBar)
        case installedApps([InstalledApp])
        case textFocus(TextFocus)
        case frontApp(FrontApp)
        case lockState(Bool)
        case agentActivity([String])
        case failed(String)
        case closed
    }

    /// Called on the main queue.
    var onEvent: ((Event) -> Void)?
    /// Called on the network queue, to keep video off the main thread.
    var onVideo: ((VideoPacket) -> Void)?
    /// Cuadros Opus de la computadora (llegan en la cola de red).
    var onAudio: ((AudioPacket) -> Void)?

    private let framed: FramedConnection
    private let queue = DispatchQueue(label: "atalaya.viewer.net", qos: .userInteractive)
    private let identity = Identity.loadOrCreate(account: "viewer-identity")
    private let ephemeral = Curve25519.KeyAgreement.PrivateKey()
    private let hello: Hello
    private var ack: HelloAck?
    private var transcript = Data()
    private var authenticated = false
    private var failedReason: String?

    init(endpoint: NWEndpoint, pixelWidth: Int, pixelHeight: Int, maxFPS: Int, density: Double) {
        framed = FramedConnection(connection: NWConnection(to: endpoint, using: FramedConnection.tcpParameters()),
                                  queue: queue)
        hello = Hello(deviceName: UIDevice.current.name,
                      ephemeralKey: ephemeral.publicKey.rawRepresentation,
                      identityKey: identity.publicKey,
                      screenPixelWidth: pixelWidth,
                      screenPixelHeight: pixelHeight,
                      maxFPS: maxFPS,
                      codecs: [.h264, .hevc],
                      density: density,
                      deviceKind: UIDevice.current.userInterfaceIdiom == .pad ? "tablet" : "phone",
                      audioCodecs: ["opus"],
                      householdProof: Self.householdProof(ephemeral: ephemeral.publicKey.rawRepresentation,
                                                          identity: identity.publicKey))
    }

    /// Optional shared-key proof for HELLO (AtalayaKit `Household`). The public app ships without a key,
    /// so this is always nil and every new computer is paired with its 6-digit code.
    static func householdProof(ephemeral: Data, identity: Data) -> Data? {
        nil
    }

    func start() {
        framed.onReady = { [weak self] in
            guard let self else { return }
            self.framed.send(.hello, json: self.hello)
        }
        framed.onFrame = { [weak self] type, payload in self?.handle(type, payload) }
        framed.onClose = { [weak self] error in
            guard let self else { return }
            let reason = self.failedReason ?? (self.authenticated ? nil : error.map { "\($0.localizedDescription)" })
            self.emit(reason.map { .failed($0) } ?? .closed)
        }
        framed.start()
    }

    func close() { framed.close() }

    // MARK: Handshake

    private func handle(_ type: MessageType, _ payload: Data) {
        do {
            switch type {
            case .helloAck:
                try handleAck(try Wire.decode(HelloAck.self, payload))
            case .authFailed:
                failedReason = (try? Wire.decode(AuthFailed.self, payload).reason) ?? "La computadora rechazó la conexión."
                framed.close()
            case .sessionConfig:
                let config = try Wire.decode(SessionConfig.self, payload)
                if let ack {
                    // Pin the host key only once pairing has fully succeeded.
                    UserDefaults.standard.set(ack.identityKey, forKey: "hostKey.\(ack.hostID)")
                }
                authenticated = true
                emit(.config(config, hostName: ack?.hostName ?? "Mac"))
            case .video:
                onVideo?(try VideoPacket(decoding: payload))
            case .audio:
                onAudio?(try AudioPacket(decoding: payload))
            case .agentState:
                emit(.agentState(try Wire.decode(AgentState.self, payload)))
            case .agentRequest:
                emit(.agentRequest(try Wire.decode(AgentRequest.self, payload)))
            case .clipboard:
                emit(.clipboard(try Wire.decode(ClipboardPayload.self, payload).text))
            case .textFocus:
                emit(.textFocus(try Wire.decode(TextFocus.self, payload)))
            case .frontApp:
                emit(.frontApp(try Wire.decode(FrontApp.self, payload)))
            case .lockState:
                emit(.lockState(try Wire.decode(LockState.self, payload).locked))
            case .agentActivity:
                emit(.agentActivity(try Wire.decode(AgentActivity.self, payload).lines))
            case .installedApps:
                emit(.installedApps(try Wire.decode(InstalledApps.self, payload).apps))
            case .menuBar:
                emit(.menuBar(try Wire.decode(RemoteMenuBar.self, payload)))
            case .appList:
                emit(.appList(try Wire.decode(AppList.self, payload).apps))
            case .pong:
                break
            default:
                break
            }
        } catch {
            NSLog("[Viewer] bad \(type): \(error)")
        }
    }

    private func handleAck(_ a: HelloAck) throws {
        guard a.version == atalayaProtocolVersion else {
            failedReason = "La computadora tiene otra versión de Atalaya OS. Actualiza las dos."
            framed.close()
            return
        }
        transcript = Handshake.transcript(clientEphemeral: hello.ephemeralKey, serverEphemeral: a.ephemeralKey,
                                          clientIdentity: hello.identityKey, serverIdentity: a.identityKey)
        guard Identity.verify(signature: a.signature, data: transcript, publicKey: a.identityKey) else {
            failedReason = "No se pudo verificar la identidad de la computadora."
            framed.close()
            return
        }
        if let pinned = UserDefaults.standard.data(forKey: "hostKey.\(a.hostID)"), pinned != a.identityKey {
            failedReason = "La identidad de esta computadora cambió desde que la emparejaste. Si reinstalaste Atalaya OS en ella, quítala de la lista y vuelve a emparejar."
            framed.close()
            return
        }
        ack = a
        if a.needsCode {
            emit(.needsCode(hostName: a.hostName))
        } else {
            try finishAuth(code: nil)
        }
    }

    /// Called with the code the person typed (or nil for a known device).
    func submitCode(_ code: String) {
        queue.async {
            do { try self.finishAuth(code: code) } catch {
                self.failedReason = "No se pudo emparejar. Revisa el código."
                self.framed.close()
            }
        }
    }

    private func finishAuth(code: String?) throws {
        guard let ack else { return }
        framed.channel = try Handshake.channel(ephemeral: ephemeral, peerEphemeral: ack.ephemeralKey,
                                               transcript: transcript, code: code, isServer: false)
        framed.send(.auth, json: Auth(signature: identity.sign(transcript)))
    }

    // MARK: Session

    func send(_ event: InputEvent) { framed.send(.input, json: event) }
    func sendScreenSize(pixelWidth: Int, pixelHeight: Int, density: Double) {
        framed.send(.screenSize, json: ScreenSize(pixelWidth: pixelWidth, pixelHeight: pixelHeight, density: density))
    }
    func requestApps() { framed.send(.appListRequest) }
    /// AUDIO_CONTROL: silenciar / reactivar el audio sin reconectar.
    func setAudio(enabled: Bool) { framed.send(.audioControl, json: AudioControl(enabled: enabled)) }
    func sendMic(_ packet: AudioPacket) { framed.send(.micAudio, packet.encoded()) }
    func systemAction(_ action: String) { framed.send(.systemAction, json: SystemAction(action: action)) }
    func focusApp(_ pid: Int32) { framed.send(.focusApp, json: FocusApp(pid: pid)) }
    func requestMenus() { framed.send(.menuRequest) }
    func requestInstalledApps() { framed.send(.installedAppsRequest) }
    func launchApp(_ path: String) { framed.send(.launchApp, json: LaunchApp(path: path)) }
    func copyAgentSetup() { framed.send(.agentSetup) }
    func releaseControl() { framed.send(.releaseControl) }
    func watch(agent: Bool) { framed.send(.watch, json: Watch(agent: agent)) }
    func pickMenu(_ path: [Int]) { framed.send(.menuPick, json: MenuPick(path: path)) }
    func requestKeyframe() { framed.send(.requestKeyframe) }
    func sendClipboard(_ text: String) { framed.send(.clipboard, json: ClipboardPayload(text: text)) }
    func requestClipboard() { framed.send(.clipboardRequest) }
    func decide(_ request: AgentRequest, allow: Bool) {
        framed.send(.agentDecision, json: AgentDecision(id: request.id, allow: allow))
    }
    func pauseAgent() { framed.send(.pause) }
    func resumeAgent() { framed.send(.resume) }

    private func emit(_ event: Event) {
        DispatchQueue.main.async { self.onEvent?(event) }
    }

    static func forgetHost(id: String) {
        UserDefaults.standard.removeObject(forKey: "hostKey.\(id)")
    }
}
