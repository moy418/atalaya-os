import AppKit
import AtalayaKit

/// The MCP tools agents use to see and drive the workspace display.
/// Coordinates are pixels of the most recent screenshot, origin top-left.
final class AgentTools {
    struct Result {
        var content: [[String: Any]]
        var isError: Bool
        static func text(_ s: String) -> Result { Result(content: [["type": "text", "text": s]], isError: false) }
        static func fail(_ s: String) -> Result { Result(content: [["type": "text", "text": s]], isError: true) }
    }

    private weak var controller: HostController?
    private let lock = NSLock()
    private var shotSize = CGSize.zero
    private var targets: [String: CGPoint] = [:]   // "t3" / "e12" -> screenshot coordinates
    /// On a display of its own, the agent's keys go straight to the app it last opened or clicked.
    private var quietPid: pid_t?

    private func quietTarget() -> pid_t? {
        guard controller?.agentDisplay != nil else { return nil }
        return lock.withLock { quietPid }
    }

    static let sensitiveBundleIDs: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
        "com.apple.keychainaccess", "com.apple.Passwords", "com.1password.1password",
        "com.agilebits.onepassword7", "com.bitwarden.desktop", "com.apple.systempreferences"
    ]

    init(controller: HostController) {
        self.controller = controller
    }

    // MARK: Definitions

    static let instructions = """
    Atalaya lets you use a Mac display that a person is watching from their iPhone or iPad.
    Start with request_control and a short reason; the person must approve it. You usually get a display of \
    your own, beside the person's: bring apps onto it with open_app. Then use screenshot to look, \
    and click / type_text / press_keys / scroll / drag to act. Coordinates are pixels of your latest screenshot \
    (origin top-left); you can also pass a target id (t# from screenshot text, e# from list_elements).
    The person can pause you at any time: a result starting with PAUSED means stop and poll status until it \
    says you have control again. LOCKED means the Mac is locked and only the person can unlock it.
    Call release_control when you are done.
    """

    private static func obj(_ props: [String: Any], required: [String] = []) -> [String: Any] {
        ["type": "object", "properties": props, "required": required]
    }
    private static let num: [String: Any] = ["type": "number"]
    private static let str: [String: Any] = ["type": "string"]

    static let definitions: [[String: Any]] = [
        ["name": "status",
         "description": "Who controls the workspace display, whether you are paused, whether the Mac is locked, and the display size.",
         "inputSchema": obj([:])],
        ["name": "request_control",
         "description": "Ask the person for control of the workspace display. Blocks up to 60 s for their answer.",
         "inputSchema": obj(["reason": ["type": "string", "description": "One sentence the person will read."]],
                            required: ["reason"])],
        ["name": "release_control",
         "description": "Hand control back to the person.",
         "inputSchema": obj([:])],
        ["name": "screenshot",
         "description": "Capture the workspace display. Returns the image and, unless ocr is false, the visible text lines with ids (t#) and centers you can click.",
         "inputSchema": obj(["ocr": ["type": "boolean", "description": "Recognize text (default true)."]])],
        ["name": "list_elements",
         "description": "List clickable controls of the frontmost app (or the named app) that are on the workspace display, with ids (e#) and centers in screenshot pixels.",
         "inputSchema": obj(["app": ["type": "string", "description": "App name; default frontmost."]])],
        ["name": "click",
         "description": "Click at x,y or on a target id. button: left (default), right or middle. count 2 = double click.",
         "inputSchema": obj(["x": num, "y": num, "target": str,
                             "button": ["type": "string", "enum": ["left", "right", "middle"]],
                             "count": ["type": "integer", "minimum": 1, "maximum": 3]])],
        ["name": "move",
         "description": "Move the pointer to x,y or a target id (hover).",
         "inputSchema": obj(["x": num, "y": num, "target": str])],
        ["name": "drag",
         "description": "Press at from_x,from_y, move to to_x,to_y, release.",
         "inputSchema": obj(["from_x": num, "from_y": num, "to_x": num, "to_y": num],
                            required: ["from_x", "from_y", "to_x", "to_y"])],
        ["name": "scroll",
         "description": "Scroll at x,y by dx,dy screenshot pixels. dy > 0 shows content further down, dx > 0 further right.",
         "inputSchema": obj(["x": num, "y": num, "dx": num, "dy": num], required: ["x", "y"])],
        ["name": "type_text",
         "description": "Type text into the focused field. \\n presses Return and \\t presses Tab.",
         "inputSchema": obj(["text": str], required: ["text"])],
        ["name": "press_keys",
         "description": "Press a key combination such as \"cmd+s\", \"cmd+shift+t\", \"escape\", \"down\". Several combos can be given separated by spaces.",
         "inputSchema": obj(["keys": str], required: ["keys"])],
        ["name": "open_app",
         "description": "Launch or activate an app by name (\"Safari\") or bundle id, and bring its windows onto the workspace display.",
         "inputSchema": obj(["name": str], required: ["name"])],
        ["name": "clipboard_read",
         "description": "Read the Mac clipboard as text.",
         "inputSchema": obj([:])],
        ["name": "clipboard_write",
         "description": "Put text on the Mac clipboard.",
         "inputSchema": obj(["text": str], required: ["text"])],
        ["name": "batch",
         "description": "Run several actions in order, stopping at the first failure. Each item is {\"tool\": name, ...arguments}; allowed tools: click, move, drag, scroll, type_text, press_keys, open_app, clipboard_write, screenshot, wait. wait takes {\"seconds\": n}.",
         "inputSchema": obj(["actions": ["type": "array", "items": ["type": "object"]]], required: ["actions"])]
    ]

    // MARK: Dispatch

    func call(name: String, arguments: [String: Any], agent: String) async -> Result {
        let result = await run(name: name, arguments: arguments, agent: agent)
        let firstText = result.content.first?["text"] as? String ?? ""
        let outcome = result.isError ? "error: " + String(firstText.prefix(80)) : "ok"
        controller?.log.record(agent: agent, tool: name, arguments: arguments, outcome: outcome)
        return result
    }

    private func run(name: String, arguments a: [String: Any], agent: String) async -> Result {
        guard let controller else { return .fail("Atalaya is shutting down.") }
        switch name {
        case "status":
            return status()
        case "request_control":
            let reason = (a["reason"] as? String) ?? "No reason given"
            if SystemState.isScreenLocked { return .fail("LOCKED: the Mac is locked; only the person can unlock it.") }
            let ok = await controller.arbiter.requestControl(agent: agent, reason: reason)
            guard ok else { return .fail("The person declined, or did not answer within 60 seconds.") }
            await controller.prepareAgentDisplay()
            lock.withLock { quietPid = nil }
            if controller.agentDisplay != nil {
                return .text("Control granted. You have a display of your own (empty for now): use open_app to bring an app onto it, then take a screenshot. The person keeps working on theirs and can watch you.")
            }
            return .text("Control granted. Take a screenshot to begin.")
        case "release_control":
            controller.arbiter.release()
            return .text("Control returned to the person.")
        default:
            break
        }

        if let blocked = await gate(agent: agent) { return blocked }

        switch name {
        case "screenshot":
            return await screenshot(ocr: (a["ocr"] as? Bool) ?? true)
        case "list_elements":
            return await listElements(appName: a["app"] as? String)
        case "click":
            guard let p = point(a, "x", "y") else { return .fail("Give x and y, or a known target id.") }
            let button = MouseButton(rawValue: (a["button"] as? String) ?? "left") ?? .left
            let count = min(max((a["count"] as? Int) ?? 1, 1), 3)
            let g = global(p)
            if controller.agentDisplay != nil {
                if let pid = QuietInput.pid(at: g) { lock.withLock { quietPid = pid } }
                // A plain click on a button goes through Accessibility: the person's pointer stays put.
                var pressed = false
                if button == .left && count == 1 {
                    pressed = await MainActor.run { QuietInput.press(at: g) }
                }
                if pressed { return await settled("Clicked at \(Int(p.x)),\(Int(p.y)).") }
            }
            controller.injector.click(at: g, button: button, count: count)
            return await settled("Clicked at \(Int(p.x)),\(Int(p.y)).")
        case "move":
            guard let p = point(a, "x", "y") else { return .fail("Give x and y, or a known target id.") }
            controller.injector.move(to: global(p))
            return await settled("Pointer at \(Int(p.x)),\(Int(p.y)).")
        case "drag":
            guard let from = point(a, "from_x", "from_y", allowTarget: false),
                  let to = point(a, "to_x", "to_y", allowTarget: false) else { return .fail("Give from_x, from_y, to_x, to_y.") }
            controller.injector.drag(from: global(from), to: global(to))
            return await settled("Dragged.")
        case "scroll":
            guard let p = point(a, "x", "y", allowTarget: false) else { return .fail("Give x and y.") }
            let scale = pointsPerShotPixel()
            controller.injector.scroll(at: global(p), dx: double(a["dx"]) * scale.width, dy: double(a["dy"]) * scale.height)
            return await settled("Scrolled.")
        case "type_text":
            guard let text = a["text"] as? String else { return .fail("Give text.") }
            controller.injector.type(text, pid: quietTarget())
            return await settled("Typed \(text.count) characters.")
        case "press_keys":
            guard let keys = a["keys"] as? String else { return .fail("Give keys, e.g. \"cmd+s\".") }
            for combo in keys.split(separator: " ") {
                guard let parsed = KeyMap.parse(String(combo)) else { return .fail("Unknown key in \"\(combo)\".") }
                controller.injector.tap(parsed.0, flags: parsed.1, pid: quietTarget())
                usleep(30_000)
            }
            return await settled("Pressed \(keys).")
        case "open_app":
            guard let appName = a["name"] as? String else { return .fail("Give name.") }
            return await openApp(appName)
        case "clipboard_read":
            let text = await MainActor.run { NSPasteboard.general.string(forType: .string) ?? "" }
            return .text(text.isEmpty ? "(clipboard is empty or not text)" : text)
        case "clipboard_write":
            let text = (a["text"] as? String) ?? ""
            await MainActor.run {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            return .text("Clipboard set (\(text.count) characters).")
        case "batch":
            return await batch(a["actions"] as? [[String: Any]] ?? [], agent: agent)
        default:
            return .fail("Unknown tool \(name).")
        }
    }

    // MARK: Gate

    private func gate(agent: String) async -> Result? {
        guard let controller else { return .fail("Atalaya is shutting down.") }
        if SystemState.isScreenLocked { return .fail("LOCKED: the Mac is locked; only the person can unlock it.") }
        switch controller.arbiter.mode {
        case .none:
            return .fail("You don't have control. Call request_control with a reason first.")
        case .paused:
            return .fail("PAUSED: the person took over. Call status until it says you have control again.")
        case .agent:
            break
        }
        guard controller.arbiter.currentAgent == agent else {
            return .fail("Another agent (\(controller.arbiter.currentAgent ?? "?")) has control right now.")
        }
        let targetApp = quietTarget().flatMap { NSRunningApplication(processIdentifier: $0) }
            ?? NSWorkspace.shared.frontmostApplication
        if let app = targetApp, let bundleID = app.bundleIdentifier,
           Self.sensitiveBundleIDs.contains(bundleID) {
            let ok = await controller.arbiter.confirmSensitiveApp(app.localizedName ?? bundleID, bundleID: bundleID, agent: agent)
            if !ok { return .fail("The person did not allow working in \(app.localizedName ?? bundleID).") }
        }
        return nil
    }

    // MARK: Tools

    private func status() -> Result {
        guard let controller else { return .fail("Shutting down.") }
        let s = controller.arbiter.state
        let b = controller.agentTarget.bounds
        var lines: [String] = []
        if !s.controlling { lines.append("Control: the person (call request_control).") }
        else if s.paused { lines.append("Control: PAUSED by the person (agent: \(s.agentName ?? "?")).") }
        else { lines.append("Control: \(s.agentName ?? "agent") — you may act.") }
        lines.append("Mac locked: \(SystemState.isScreenLocked ? "yes" : "no").")
        lines.append("Viewer connected: \(controller.viewerName ?? "none").")
        lines.append("Workspace display: \(Int(b.width))x\(Int(b.height)) points.")
        if let app = NSWorkspace.shared.frontmostApplication { lines.append("Frontmost app: \(app.localizedName ?? "?").") }
        return .text(lines.joined(separator: "\n"))
    }

    private func screenshot(ocr: Bool) async -> Result {
        guard let controller, controller.agentTarget.isActive else { return .fail("The workspace display is not available.") }
        let b = controller.agentTarget.bounds
        // Points resolution, capped so the long edge stays model-friendly.
        let scale = min(1.0, 1568.0 / max(b.width, b.height))
        let w = Int((b.width * scale).rounded()), h = Int((b.height * scale).rounded())
        do {
            let image = try await Screenshot.capture(displayID: controller.agentTarget.displayID, width: w, height: h)
            guard let jpeg = Screenshot.jpeg(image) else { return .fail("Could not encode the screenshot.") }
            var newTargets: [String: CGPoint] = [:]
            var text = "Screenshot \(w)x\(h) px. Frontmost app: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")."
            if ocr {
                let lines = OCR.recognize(image).prefix(250)
                if !lines.isEmpty { text += "\nText on screen (id \"text\" @ center):" }
                for (i, line) in lines.enumerated() {
                    let id = "t\(i + 1)"
                    let c = CGPoint(x: line.rect.midX, y: line.rect.midY)
                    newTargets[id] = c
                    text += "\n\(id) \"\(line.text)\" @ \(Int(c.x)),\(Int(c.y))"
                }
            }
            lock.withLock {
                shotSize = CGSize(width: w, height: h)
                targets = targets.filter { $0.key.hasPrefix("e") }.merging(newTargets) { $1 }
            }
            return Result(content: [["type": "image", "data": jpeg.base64EncodedString(), "mimeType": "image/jpeg"],
                                    ["type": "text", "text": text]], isError: false)
        } catch {
            return .fail("Screenshot failed: \(error.localizedDescription). Is Screen Recording allowed for Atalaya?")
        }
    }

    private func listElements(appName: String?) async -> Result {
        guard let controller else { return .fail("Shutting down.") }
        let app: NSRunningApplication?
        if let appName {
            app = NSWorkspace.shared.runningApplications.first {
                $0.localizedName?.caseInsensitiveCompare(appName) == .orderedSame || $0.bundleIdentifier == appName
            }
        } else {
            app = NSWorkspace.shared.frontmostApplication
        }
        guard let app else { return .fail("App not found.") }
        let bounds = controller.agentTarget.bounds
        let elements = AX.scan(pid: app.processIdentifier, within: bounds)
        if elements.isEmpty {
            return .text("No controls of \(app.localizedName ?? "the app") found on the workspace display. Use screenshot text ids or coordinates.")
        }
        var newTargets: [String: CGPoint] = [:]
        var out = "\(app.localizedName ?? "App") controls (id role \"label\" @ center, screenshot pixels):"
        for (i, e) in elements.enumerated() {
            let id = "e\(i + 1)"
            let c = shot(CGPoint(x: e.frame.midX, y: e.frame.midY))
            newTargets[id] = c
            out += "\n\(id) \(e.role) \"\(e.label)\" @ \(Int(c.x)),\(Int(c.y))"
        }
        lock.withLock { targets = targets.filter { $0.key.hasPrefix("t") }.merging(newTargets) { $1 } }
        return .text(out)
    }

    private func openApp(_ name: String) async -> Result {
        guard let controller else { return .fail("Shutting down.") }
        let ws = NSWorkspace.shared
        var url = ws.urlForApplication(withBundleIdentifier: name)
        if url == nil {
            let file = name.hasSuffix(".app") ? name : name + ".app"
            let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                        "/Applications/Utilities", NSHomeDirectory() + "/Applications"]
            url = dirs.map { URL(fileURLWithPath: $0).appendingPathComponent(file) }
                .first { FileManager.default.fileExists(atPath: $0.path) }
        }
        guard let url else { return .fail("No app named \(name) found.") }
        let config = NSWorkspace.OpenConfiguration()
        // On its own display the agent's app must not take the person's keyboard focus.
        config.activates = controller.agentDisplay == nil
        do {
            let app = try await ws.openApplication(at: url, configuration: config)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            AX.moveWindows(pid: app.processIdentifier, into: controller.agentTarget.bounds)
            lock.withLock { quietPid = app.processIdentifier }
            return .text("Opened \(app.localizedName ?? name) on the workspace display. Take a screenshot to see it.")
        } catch {
            return .fail("Could not open \(name): \(error.localizedDescription)")
        }
    }

    private func batch(_ actions: [[String: Any]], agent: String) async -> Result {
        let allowed: Set<String> = ["click", "move", "drag", "scroll", "type_text", "press_keys", "open_app",
                                    "clipboard_write", "screenshot", "wait"]
        var log: [String] = []
        var last: Result?
        for (i, action) in actions.enumerated() {
            guard let tool = action["tool"] as? String, allowed.contains(tool) else {
                return .fail((log + ["#\(i + 1): unsupported or missing tool"]).joined(separator: "\n"))
            }
            if tool == "wait" {
                let s = min(max(double(action["seconds"]), 0), 10)
                try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000))
                log.append("#\(i + 1) wait \(s)s")
                continue
            }
            let r = await run(name: tool, arguments: action, agent: agent)
            let text = r.content.compactMap { $0["text"] as? String }.first ?? ""
            log.append("#\(i + 1) \(tool): \(text.split(separator: "\n").first ?? "")")
            if r.isError { return .fail(log.joined(separator: "\n")) }
            last = r
        }
        var content: [[String: Any]] = [["type": "text", "text": log.joined(separator: "\n")]]
        if let last, last.content.contains(where: { ($0["type"] as? String) == "image" }) {
            content = last.content + content
        }
        return Result(content: content, isError: false)
    }

    // MARK: Coordinates

    private func pointsPerShotPixel() -> CGSize {
        let b = controller?.agentTarget.bounds ?? .zero
        let size = lock.withLock { shotSize }
        guard size.width > 0, size.height > 0 else { return CGSize(width: 1, height: 1) }
        return CGSize(width: b.width / size.width, height: b.height / size.height)
    }

    /// Screenshot pixels -> global points.
    private func global(_ p: CGPoint) -> CGPoint {
        let b = controller?.agentTarget.bounds ?? .zero
        let s = pointsPerShotPixel()
        return CGPoint(x: b.minX + p.x * s.width, y: b.minY + p.y * s.height)
    }

    /// Global points -> screenshot pixels.
    private func shot(_ p: CGPoint) -> CGPoint {
        let b = controller?.agentTarget.bounds ?? .zero
        let s = pointsPerShotPixel()
        return CGPoint(x: (p.x - b.minX) / s.width, y: (p.y - b.minY) / s.height)
    }

    private func point(_ a: [String: Any], _ xKey: String, _ yKey: String, allowTarget: Bool = true) -> CGPoint? {
        if allowTarget, let target = a["target"] as? String {
            return lock.withLock { targets[target] }
        }
        guard let x = a[xKey] as? Double, let y = a[yKey] as? Double else { return nil }
        return CGPoint(x: x, y: y)
    }

    private func double(_ v: Any?) -> Double { (v as? Double) ?? 0 }

    /// Gives the UI a moment to react before the agent looks again.
    private func settled(_ message: String) async -> Result {
        try? await Task.sleep(nanoseconds: 150_000_000)
        return .text(message)
    }
}
