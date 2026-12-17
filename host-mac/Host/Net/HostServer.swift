import Foundation
import Network
import AtalayaKit

/// Listens on TCP 47700 and advertises `_atalaya._tcp` over Bonjour as `"<name> (Mac)"`.
/// Over Tailscale the viewer connects to the Mac's tailnet name or IP on the same port.
final class HostServer {
    let identity = Identity.loadOrCreate(account: "host-identity")
    let hostID: String
    let displayName: String
    let queue = DispatchQueue(label: "atalaya.server", qos: .userInteractive)

    private var listener: NWListener?
    private var sessions: [ObjectIdentifier: HostSession] = [:]
    private(set) weak var activeSession: HostSession?
    private weak var controller: HostController?

    init(controller: HostController) {
        self.controller = controller
        if let saved = UserDefaults.standard.string(forKey: "hostID") {
            hostID = saved
        } else {
            hostID = UUID().uuidString
            UserDefaults.standard.set(hostID, forKey: "hostID")
        }
        displayName = Self.makeDisplayName()
    }

    static func makeDisplayName() -> String {
        let raw = (Host.current().localizedName ?? "Mac").trimmingCharacters(in: .whitespacesAndNewlines)
        let base = raw.isEmpty ? "Mac" : raw
        return base.hasSuffix(" (Mac)") ? base : "\(base) (Mac)"
    }

    func start() {
        do {
            let l = try NWListener(using: FramedConnection.tcpParameters(),
                                   on: NWEndpoint.Port(rawValue: atalayaDefaultPort)!)
            var txt = NWTXTRecord()
            txt["v"] = String(atalayaProtocolVersion)
            txt["id"] = hostID
            l.service = NWListener.Service(name: displayName, type: atalayaServiceType, domain: nil, txtRecord: txt)
            l.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            l.stateUpdateHandler = { state in hostLog("[Server] listener \(state)") }
            l.start(queue: queue)
            listener = l
            hostLog("[Server] Bonjour: \"\(displayName)\" (\(atalayaServiceType)) on port \(atalayaDefaultPort)")
        } catch {
            hostLog("[Server] could not listen on \(atalayaDefaultPort): \(error)")
        }
    }

    private func accept(_ connection: NWConnection) {
        guard let controller else { return }
        let session = HostSession(connection: connection, server: self, controller: controller)
        sessions[ObjectIdentifier(session)] = session
        session.start()
    }

    /// Called on `queue` once a viewer has authenticated. One viewer at a time: a new one replaces the old.
    func didAuthenticate(_ session: HostSession) {
        if let old = activeSession, old !== session { old.end(reason: "Another device connected") }
        activeSession = session
    }

    func didEnd(_ session: HostSession) {
        sessions.removeValue(forKey: ObjectIdentifier(session))
        if activeSession === session {
            activeSession = nil
            controller?.viewerDisconnected()
        }
    }
}
