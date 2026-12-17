import Foundation

/// NSLog plus a copy in ~/Library/Logs/Atalaya OS/host.log, for reading without Xcode.
private let hostLogQueue = DispatchQueue(label: "atalaya.hostlog")
private let hostLogURL: URL = {
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Atalaya OS", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("host.log")
}()

func hostLog(_ message: String) {
    NSLog("%@", message)
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
    hostLogQueue.async {
        if let h = try? FileHandle(forWritingTo: hostLogURL) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? Data(line.utf8).write(to: hostLogURL)
        }
    }
}

/// Every agent tool call is written to ~/Library/Logs/Atalaya OS/agent-actions.log (one JSON object per line).
final class ActionLog {
    private let queue = DispatchQueue(label: "atalaya.log")
    private let url: URL
    private(set) var recent: [String] = []
    var onAppend: (([String]) -> Void)?

    init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Atalaya OS", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("agent-actions.log")
    }

    var path: String { url.path }

    func record(agent: String, tool: String, arguments: [String: Any], outcome: String) {
        let time = ISO8601DateFormatter().string(from: Date())
        var safeArgs = arguments
        // Typed text can be private; keep only its length.
        if let text = safeArgs["text"] as? String { safeArgs["text"] = "<\(text.count) chars>" }
        let entry: [String: Any] = ["time": time, "agent": agent, "tool": tool, "args": safeArgs, "outcome": outcome]
        queue.async {
            guard let data = try? JSONSerialization.data(withJSONObject: entry),
                  var line = String(data: data, encoding: .utf8) else { return }
            line += "\n"
            if let handle = try? FileHandle(forWritingTo: self.url) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: self.url)
            }
            let short = "\(time.suffix(9).prefix(8)) \(agent): \(tool) – \(outcome)"
            self.recent = Array((self.recent + [short]).suffix(30))
            let snapshot = self.recent
            DispatchQueue.main.async { self.onAppend?(snapshot) }
        }
    }
}
