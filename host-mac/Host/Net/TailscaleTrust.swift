import Foundation
import Network

/// Auto-pairs connections arriving from the owner's own Tailscale devices (`100.64.0.0/10` or
/// `fd7a:115c:a1e0::/48`) when `tailscale whois` confirms the same UserID and no node tags.
/// Mirrors `host-pc/atalaya_host/tailnet.py`.
enum TailscaleTrust {
    private static let knownPaths = [
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
        "/opt/homebrew/bin/tailscale",
        "/usr/local/bin/tailscale"
    ]

    static func peerIP(from connection: NWConnection) -> String? {
        if let ip = extractIP(from: connection.currentPath?.remoteEndpoint) {
            return ip
        }
        return extractIP(from: connection.endpoint)
    }

    private static func extractIP(from endpoint: NWEndpoint?) -> String? {
        guard let endpoint else { return nil }
        guard case .hostPort(let host, _) = endpoint else { return nil }
        switch host {
        case .ipv4(let addr):
            let bytes = [UInt8](addr.rawValue)
            guard bytes.count == 4 else { return nil }
            return "\(bytes[0]).\(bytes[1]).\(bytes[2]).\(bytes[3])"
        case .ipv6(let addr):
            let bytes = [UInt8](addr.rawValue)
            guard bytes.count == 16 else { return nil }
            // IPv4-mapped IPv6 ::ffff:a.b.c.d
            if bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xff, bytes[11] == 0xff {
                return "\(bytes[12]).\(bytes[13]).\(bytes[14]).\(bytes[15])"
            }
            var groups: [String] = []
            groups.reserveCapacity(8)
            for i in stride(from: 0, to: 16, by: 2) {
                let word = (UInt16(bytes[i]) << 8) | UInt16(bytes[i + 1])
                groups.append(String(word, radix: 16))
            }
            return groups.joined(separator: ":")
        case .name(let name, _):
            return name.split(separator: "%", maxSplits: 1).first.map(String.init)
        @unknown default:
            return nil
        }
    }

    static func isTailscaleAddress(_ ip: String) -> Bool {
        let clean = ip.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "%", maxSplits: 1)
            .first
            .map(String.init) ?? ""
        guard !clean.isEmpty else { return false }

        if let v4 = parseIPv4(clean) {
            // 100.64.0.0/10 -> first octet 100, top 2 bits of second octet == 01 (64...127)
            return v4[0] == 100 && (v4[1] & 0xC0) == 64
        }
        if let v6 = parseIPv6(clean) {
            if v6[0..<10].allSatisfy({ $0 == 0 }), v6[10] == 0xff, v6[11] == 0xff {
                return v6[12] == 100 && (v6[13] & 0xC0) == 64
            }
            // fd7a:115c:a1e0::/48
            return v6[0] == 0xfd && v6[1] == 0x7a && v6[2] == 0x11 && v6[3] == 0x5c && v6[4] == 0xa1 && v6[5] == 0xe0
        }
        return false
    }

    static func findExecutable() -> String? {
        let fm = FileManager.default
        let appBinary = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
        if fm.isExecutableFile(atPath: appBinary) {
            return appBinary
        }
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in pathEnv.split(separator: ":") where !dir.isEmpty {
            let candidate = String(dir) + "/tailscale"
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        for path in knownPaths where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    /// Returns the peer's Tailscale device name if `ip` belongs to the same Tailscale owner and is untagged.
    static func sameOwner(ip: String) -> String? {
        let cleanIP = ip.split(separator: "%", maxSplits: 1).first.map(String.init) ?? ip
        guard isTailscaleAddress(cleanIP), let exe = findExecutable() else {
            return nil
        }
        guard let me = runJSON(exe: exe, args: ["status", "--json"]),
              let who = runJSON(exe: exe, args: ["whois", "--json", cleanIP]) else {
            return nil
        }

        let selfDict = me["Self"] as? [String: Any]
        let myUserID = (selfDict?["UserID"] as? NSNumber)?.int64Value ?? 0
        let userProfile = who["UserProfile"] as? [String: Any]
        let peerUserID = (userProfile?["ID"] as? NSNumber)?.int64Value ?? 0
        let node = who["Node"] as? [String: Any]
        let tags = node?["Tags"] as? [Any]

        guard myUserID != 0, peerUserID == myUserID, (tags == nil || tags!.isEmpty) else {
            return nil
        }
        if let computed = node?["ComputedName"] as? String, !computed.isEmpty {
            return computed
        }
        if let name = node?["Name"] as? String, !name.isEmpty {
            return name
        }
        return cleanIP
    }

    // MARK: - Helpers

    private static func runJSON(exe: String, args: [String], timeout: TimeInterval = 2.0) -> [String: Any]? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: exe)
        proc.arguments = args
        let stdout = Pipe()
        proc.standardOutput = stdout
        proc.standardError = FileHandle.nullDevice

        let done = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in done.signal() }

        var outputData = Data()
        let readGroup = DispatchGroup()

        do {
            try proc.run()
        } catch {
            return nil
        }

        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            outputData = stdout.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }

        if done.wait(timeout: .now() + timeout) == .timedOut {
            proc.terminate()
            _ = done.wait(timeout: .now() + 0.5)
            _ = readGroup.wait(timeout: .now() + 0.5)
            return nil
        }
        _ = readGroup.wait(timeout: .now() + 0.5)

        guard proc.terminationStatus == 0, !outputData.isEmpty else {
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: outputData)) as? [String: Any]
    }

    private static func parseIPv4(_ s: String) -> [UInt8]? {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(4)
        for p in parts {
            guard !p.isEmpty, let val = UInt8(p) else { return nil }
            out.append(val)
        }
        return out
    }

    private static func parseIPv6(_ s: String) -> [UInt8]? {
        let halves = s.components(separatedBy: "::")
        guard halves.count <= 2 else { return nil }

        func parseSide(_ side: String) -> [UInt16]? {
            if side.isEmpty { return [] }
            let parts = side.split(separator: ":", omittingEmptySubsequences: false)
            var words: [UInt16] = []
            for (idx, p) in parts.enumerated() {
                if p.contains("."), idx == parts.count - 1, let v4 = parseIPv4(String(p)) {
                    words.append((UInt16(v4[0]) << 8) | UInt16(v4[1]))
                    words.append((UInt16(v4[2]) << 8) | UInt16(v4[3]))
                } else {
                    guard !p.isEmpty, p.count <= 4, let w = UInt16(p, radix: 16) else { return nil }
                    words.append(w)
                }
            }
            return words
        }

        guard let left = parseSide(halves[0]) else { return nil }
        let words: [UInt16]
        if halves.count == 2 {
            guard let right = parseSide(halves[1]) else { return nil }
            let missing = 8 - (left.count + right.count)
            guard missing >= 0 else { return nil }
            words = left + Array(repeating: UInt16(0), count: missing) + right
        } else {
            guard left.count == 8 else { return nil }
            words = left
        }
        guard words.count == 8 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(16)
        for w in words {
            bytes.append(UInt8(w >> 8))
            bytes.append(UInt8(w & 0xff))
        }
        return bytes
    }
}
