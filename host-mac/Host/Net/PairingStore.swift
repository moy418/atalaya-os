import Foundation
import AtalayaKit

struct PairedDevice: Codable, Identifiable, Equatable {
    var identityKey: Data
    var name: String
    var pairedAt: Date
    var id: String { identityKey.base64EncodedString() }
    var fingerprint: String { Identity.fingerprint(identityKey) }
}

/// Paired viewer public keys plus brute-force protection for pairing codes.
/// After 3 wrong codes pairing pauses for a minute; after 10 it stays locked until unlocked from the menu.
final class PairingStore {
    private let defaultsKey = "pairedDevices"
    private let lock = NSLock()
    private(set) var devices: [PairedDevice] = []
    private var failures = 0
    private var pausedUntil: Date?
    private(set) var lockedOut = false

    var onChange: (() -> Void)?

    init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let saved = try? JSONDecoder().decode([PairedDevice].self, from: data) {
            devices = saved
        }
    }

    func isPaired(_ key: Data) -> Bool {
        lock.withLock { devices.contains { $0.identityKey == key } }
    }

    func add(_ key: Data, name: String) {
        lock.withLock {
            devices.removeAll { $0.identityKey == key }
            devices.append(PairedDevice(identityKey: key, name: name, pairedAt: Date()))
            failures = 0
            save()
        }
        onChange?()
    }

    func remove(_ device: PairedDevice) {
        lock.withLock {
            devices.removeAll { $0.identityKey == device.identityKey }
            save()
        }
        onChange?()
    }

    /// nil when a new pairing attempt may start, otherwise the reason it may not.
    func pairingBlockedReason() -> String? {
        lock.withLock {
            if lockedOut { return "Pairing is locked after too many wrong codes. Unlock it from the Mac's menu bar." }
            if let until = pausedUntil, until > Date() {
                return "Too many wrong codes. Try again in \(Int(until.timeIntervalSinceNow) + 1) s."
            }
            return nil
        }
    }

    func recordFailure() {
        lock.withLock {
            failures += 1
            if failures >= 10 { lockedOut = true }
            else if failures % 3 == 0 { pausedUntil = Date().addingTimeInterval(60) }
        }
        onChange?()
    }

    func unlock() {
        lock.withLock {
            failures = 0
            lockedOut = false
            pausedUntil = nil
        }
        onChange?()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(devices) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }
}
