import Foundation
import Network
import AtalayaKit

// MARK: - Routes

/// One way to reach a computer.
enum Route: String, Codable, CaseIterable {
    case tailscale, local
    var label: String { self == .tailscale ? "Tailscale" : "Local" }
    var icon: String { self == .tailscale ? "point.3.connected.trianglepath.dotted" : "wifi" }
    /// For the connecting screen, which is in Spanish like the rest of the session screens.
    var phrase: String { self == .tailscale ? "Por Tailscale" : "Por la red local" }
}

/// What the user picked for a computer: one route, or both in order (the other one is the fallback).
enum RoutePreference: String, Codable, CaseIterable, Identifiable {
    case automaticTailscaleFirst, automaticLocalFirst, tailscale, local
    var id: String { rawValue }
    var isAutomatic: Bool { self == .automaticTailscaleFirst || self == .automaticLocalFirst }
    var label: String {
        switch self {
        case .automaticTailscaleFirst: "Tailscale first"
        case .automaticLocalFirst: "Local first"
        case .tailscale: "Tailscale"
        case .local: "Local"
        }
    }
    var icon: String { order[0].icon }
    /// Routes to try, in order.
    var order: [Route] {
        switch self {
        case .automaticTailscaleFirst: [.tailscale, .local]
        case .automaticLocalFirst: [.local, .tailscale]
        case .tailscale: [.tailscale]
        case .local: [.local]
        }
    }
}

// MARK: - Device look

/// Which glyph a computer's card shows. `.auto` guesses from the name the host announces.
enum DeviceStyle: String, Codable, CaseIterable, Identifiable {
    case auto, macStudio, macMini, macBook, iMac, macPro, pc, laptop, server
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: "Automatic"
        case .macStudio: "Mac Studio"
        case .macMini: "Mac mini"
        case .macBook: "MacBook"
        case .iMac: "iMac"
        case .macPro: "Mac Pro"
        case .pc: "Desktop PC"
        case .laptop: "Laptop"
        case .server: "Server"
        }
    }
    var symbol: String {
        switch self {
        case .auto: "desktopcomputer"
        case .macStudio: "macstudio"
        case .macMini: "macmini"
        case .macBook, .laptop: "laptopcomputer"
        case .iMac: "desktopcomputer"
        case .macPro: "macpro.gen3"
        case .pc: "pc"
        case .server: "server.rack"
        }
    }

    static func guess(_ name: String) -> DeviceStyle {
        let n = name.lowercased()
        if n.contains("studio") { return .macStudio }
        if n.contains("mini") { return .macMini }
        if n.contains("imac") { return .iMac }
        if n.contains("mac pro") || n.contains("macpro") { return .macPro }
        if n.contains("macbook") || n.contains("air") { return .macBook }
        if n.contains("server") || n.contains("nas") || n.contains("proxmox") { return .server }
        if n.contains("laptop") || n.contains("zephyrus") || n.contains("thinkpad") { return .laptop }
        switch HostKind(name) {
        case .linux, .windows: return .pc
        case .mac: return .iMac
        }
    }
}

// MARK: - Machine

/// A computer in the Library: its name, how to reach it and how it looks.
/// A computer found with Bonjour and not saved yet is shown as a Machine too (id "bonjour:<name>").
struct Machine: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    /// The Bonjour service name the host announces ("mac-mini (Linux) · espacio"), when it was found on the network.
    var bonjourName: String?
    /// MagicDNS name or 100.x address, optionally with :port.
    var tailscaleAddress: String?
    /// Local host name or IP, optionally with :port. Empty: use Bonjour when the computer is on this network.
    var localAddress: String?
    var route: RoutePreference
    var style: DeviceStyle
    var lastConnected: Date?

    /// Name used to tell Mac, Linux and Windows apart (hosts add "(Linux)" or "(Windows)").
    var kind: HostKind { HostKind(bonjourName ?? name) }
    var glyph: String { (style == .auto ? DeviceStyle.guess(bonjourName ?? name) : style).symbol }

    static func discovered(_ name: String) -> Machine {
        Machine(id: "bonjour:" + name, name: name, bonjourName: name, tailscaleAddress: nil, localAddress: nil,
                route: .automaticLocalFirst, style: .auto, lastConnected: nil)
    }

    static func new() -> Machine {
        Machine(id: UUID().uuidString, name: "", bonjourName: nil, tailscaleAddress: nil, localAddress: nil,
                route: .automaticTailscaleFirst, style: .auto, lastConnected: nil)
    }

    func address(for route: Route) -> String? {
        let a = route == .tailscale ? tailscaleAddress : localAddress
        guard let a, !a.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return a
    }
}

/// A past connection, for the Sessions tab.
struct SessionRecord: Codable, Identifiable, Hashable {
    var id: String
    var machineID: String
    var name: String
    var route: Route
    var date: Date
}

// MARK: - Addresses

enum AddressParser {
    /// "my-mac-mini", "100.101.102.103", "mac.tailnet.ts.net:47700" or an IPv6 address.
    static func endpoint(_ address: String) -> NWEndpoint? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var host = trimmed
        var port = atalayaDefaultPort
        if let colon = trimmed.lastIndex(of: ":"), !trimmed.contains("]"), trimmed.filter({ $0 == ":" }).count == 1,
           let p = UInt16(trimmed[trimmed.index(after: colon)...]) {
            host = String(trimmed[..<colon])
            port = p
        }
        guard !host.isEmpty, let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        return .hostPort(host: NWEndpoint.Host(host), port: nwPort)
    }

    /// Best guess for addresses saved before routes existed: local names and private IPs are Local, the rest
    /// (MagicDNS short names, *.ts.net, 100.64.0.0/10) are Tailscale.
    static func looksLocal(_ address: String) -> Bool {
        let a = address.lowercased().split(separator: ":").first.map(String.init) ?? address.lowercased()
        if a.hasSuffix(".local") || a.hasSuffix(".lan") || a.hasSuffix(".home") { return true }
        let parts = a.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        switch (parts[0], parts[1]) {
        case (10, _), (192, 168): return true
        case (172, 16...31): return true
        default: return false
        }
    }
}

/// Whether an endpoint answers on TCP within `timeout` seconds (used to pick a route before connecting).
enum EndpointProbe {
    static func answers(_ endpoint: NWEndpoint, timeout: Double = 1.5) async -> Bool {
        await withCheckedContinuation { cont in
            let q = DispatchQueue(label: "atalaya.route-probe")
            let c = NWConnection(to: endpoint, using: .tcp)
            var done = false
            func finish(_ ok: Bool) {
                guard !done else { return }
                done = true
                c.cancel()
                cont.resume(returning: ok)
            }
            c.stateUpdateHandler = { st in
                switch st {
                case .ready: finish(true)
                case .failed, .waiting, .cancelled: finish(false)
                default: break
                }
            }
            c.start(queue: q)
            q.asyncAfter(deadline: .now() + timeout) { finish(false) }
        }
    }
}

// MARK: - Store

/// The Library (saved computers) and the session history, kept in UserDefaults.
final class MachineStore: ObservableObject {
    @Published private(set) var machines: [Machine] = []
    @Published private(set) var recents: [SessionRecord] = []

    private let machinesKey = "library.machines.v1"
    private let recentsKey = "library.sessions.v1"
    private let migratedKey = "library.migratedManualHosts"
    private let maxRecents = 30

    init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: machinesKey), let list = try? JSONDecoder().decode([Machine].self, from: data) {
            machines = list
        }
        if let data = d.data(forKey: recentsKey), let list = try? JSONDecoder().decode([SessionRecord].self, from: data) {
            recents = list
        }
        migrateManualHosts()
    }

    /// Computers added by address before the Library existed ("manualHosts") become Library entries once.
    private func migrateManualHosts() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: migratedKey) else { return }
        d.set(true, forKey: migratedKey)
        let saved = d.stringArray(forKey: "manualHosts") ?? []
        for address in saved where AddressParser.endpoint(address) != nil {
            var m = Machine.new()
            m.name = address
            if AddressParser.looksLocal(address) {
                m.localAddress = address
                m.route = .local
            } else {
                m.tailscaleAddress = address
                m.route = .tailscale
            }
            machines.append(m)
        }
        persist()
    }

    func isSaved(_ m: Machine) -> Bool { machines.contains { $0.id == m.id } }

    func machine(id: String) -> Machine? { machines.first { $0.id == id } }

    func machine(forBonjour name: String) -> Machine? { machines.first { $0.bonjourName == name } }

    /// Saved computers in the order they were added, then computers on this network that aren't saved yet.
    func library(discovered: [HostEntry]) -> [Machine] {
        let unsaved = discovered.filter { h in !machines.contains { $0.bonjourName == h.name } }.map { Machine.discovered($0.name) }
        return machines + unsaved
    }

    /// Adds or updates a computer.
    func save(_ m: Machine) {
        var m = m
        m.name = m.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if m.name.isEmpty { m.name = m.bonjourName ?? m.tailscaleAddress ?? m.localAddress ?? "Computer" }
        if let i = machines.firstIndex(where: { $0.id == m.id }) { machines[i] = m } else { machines.append(m) }
        persist()
    }

    func remove(_ m: Machine) {
        machines.removeAll { $0.id == m.id }
        persist()
    }

    func setRoute(_ route: RoutePreference, for m: Machine) {
        var current = machine(id: m.id) ?? m
        current.route = route
        save(current)
    }

    /// A session started: keep the computer in the Library and put it at the top of Sessions.
    func didConnect(_ connected: Machine, route: Route) {
        var m = machine(id: connected.id) ?? connected
        m.lastConnected = Date()
        save(m)
        if let first = recents.first, first.machineID == m.id {
            recents[0].date = Date()
            recents[0].route = route
            recents[0].name = m.name
        } else {
            recents.insert(SessionRecord(id: UUID().uuidString, machineID: m.id, name: m.name, route: route, date: Date()), at: 0)
            if recents.count > maxRecents { recents.removeLast(recents.count - maxRecents) }
        }
        persistRecents()
    }

    func clearRecents() {
        recents = []
        persistRecents()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(machines) { UserDefaults.standard.set(data, forKey: machinesKey) }
    }

    private func persistRecents() {
        if let data = try? JSONEncoder().encode(recents) { UserDefaults.standard.set(data, forKey: recentsKey) }
    }
}
