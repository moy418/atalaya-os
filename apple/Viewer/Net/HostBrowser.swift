import Foundation
import Network
import AtalayaKit

struct HostEntry: Identifiable, Hashable {
    var name: String
    var endpoint: NWEndpoint
    var isManual: Bool
    var id: String { (isManual ? "manual:" : "bonjour:") + name }
}

/// Finds Macs on the local network (Bonjour) and keeps manually added ones (Tailscale names or IPs).
final class HostBrowser: ObservableObject {
    @Published private(set) var discovered: [HostEntry] = []
    @Published private(set) var manual: [HostEntry] = []

    private var browser: NWBrowser?
    private let manualKey = "manualHosts"

    init() {
        let saved = UserDefaults.standard.stringArray(forKey: manualKey) ?? []
        manual = saved.compactMap(Self.manualEntry)
    }

    func start() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjour(type: atalayaServiceType, domain: nil), using: FramedConnection.tcpParameters())
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let entries = results.compactMap { result -> HostEntry? in
                if case let .service(name, _, _, _) = result.endpoint {
                    return HostEntry(name: name, endpoint: result.endpoint, isManual: false)
                }
                return nil
            }
            self?.discovered = entries.sorted { $0.name < $1.name }
        }
        b.stateUpdateHandler = { state in NSLog("[Browser] \(state)") }
        b.start(queue: .main)
        browser = b
    }

    func stop() {
        browser?.cancel()
        browser = nil
    }

    /// "my-mac-mini" , "100.101.102.103" or "host:port".
    func addManual(_ address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let entry = Self.manualEntry(trimmed), !manual.contains(where: { $0.name == trimmed }) else { return }
        manual.append(entry)
        save()
    }

    func removeManual(_ entry: HostEntry) {
        manual.removeAll { $0.id == entry.id }
        save()
    }

    private func save() {
        UserDefaults.standard.set(manual.map(\.name), forKey: manualKey)
    }

    private static func manualEntry(_ address: String) -> HostEntry? {
        guard !address.isEmpty else { return nil }
        var host = address
        var port = atalayaDefaultPort
        if let colon = address.lastIndex(of: ":"), !address.contains("]"), address.filter({ $0 == ":" }).count == 1,
           let p = UInt16(address[address.index(after: colon)...]) {
            host = String(address[..<colon])
            port = p
        }
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        return HostEntry(name: address, endpoint: .hostPort(host: NWEndpoint.Host(host), port: nwPort), isManual: true)
    }
}
