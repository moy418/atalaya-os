import Foundation
import Network
import AtalayaKit

/// Listens on TCP 47700 (or the next free port) and advertises `_atalaya._tcp` over Bonjour as `"<name> (Mac)"`.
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

    /// The port this host listens on: 47700, or the next free one (47710–47719) when another program already uses it
    /// (for example a second Atalaya host on the same Mac). Viewers find it with Bonjour either way.
    /// A fixed port can be set with `defaults write <bundle id> port -int <n>`.
    private(set) var port: UInt16 = atalayaDefaultPort

    func start() {
        let preferred = UInt16(clamping: UserDefaults.standard.integer(forKey: "port"))
        let first = preferred != 0 ? preferred : atalayaDefaultPort
        port = PortPicker.firstFree([first] + Array(47710...47719), loopbackOnly: false) ?? first
        do {
            let l = try NWListener(using: FramedConnection.tcpParameters(),
                                   on: NWEndpoint.Port(rawValue: port)!)
            var txt = NWTXTRecord()
            txt["v"] = String(atalayaProtocolVersion)
            txt["id"] = hostID
            l.service = NWListener.Service(name: displayName, type: atalayaServiceType, domain: nil, txtRecord: txt)
            l.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            l.stateUpdateHandler = { state in hostLog("[Server] listener \(state)") }
            l.start(queue: queue)
            listener = l
            hostLog("[Server] Bonjour: \"\(displayName)\" (\(atalayaServiceType)) on port \(port)")
        } catch {
            hostLog("[Server] could not listen on \(port): \(error)")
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

/// Finds a TCP port nobody is bound to yet, by trying to bind it (IPv4 and IPv6).
enum PortPicker {
    static func firstFree(_ candidates: [UInt16], loopbackOnly: Bool) -> UInt16? {
        candidates.first { isFree($0, loopbackOnly: loopbackOnly) }
    }

    static func isFree(_ port: UInt16, loopbackOnly: Bool) -> Bool {
        canBind(port, v6: false, loopbackOnly: loopbackOnly) && canBind(port, v6: true, loopbackOnly: loopbackOnly)
    }

    private static func canBind(_ port: UInt16, v6: Bool, loopbackOnly: Bool) -> Bool {
        let fd = socket(v6 ? AF_INET6 : AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return true }   // no such stack: nothing can be bound there either
        defer { close(fd) }
        if v6 {
            var addr = sockaddr_in6()
            addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            addr.sin6_family = sa_family_t(AF_INET6)
            addr.sin6_port = port.bigEndian
            addr.sin6_addr = loopbackOnly ? in6addr_loopback : in6addr_any
            return withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) == 0 }
            }
        }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: loopbackOnly ? UInt32(0x7f00_0001).bigEndian : INADDR_ANY)
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }
}
