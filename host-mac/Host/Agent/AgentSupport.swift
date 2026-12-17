import AppKit
import ApplicationServices
import ScreenCaptureKit
import Vision
import ImageIO
import UniformTypeIdentifiers
import AtalayaKit

// MARK: - Screenshots

enum Screenshot {
    static func capture(displayID: CGDirectDisplayID, width: Int, height: Int) async throws -> CGImage {
        let display = try await shareableDisplay(for: displayID)
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.showsCursor = true
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    static func jpeg(_ image: CGImage, quality: Double = 0.7) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}

// MARK: - Text recognition

enum OCR {
    struct Line {
        let text: String
        let rect: CGRect   // image pixels, origin top-left
    }

    static func recognize(_ image: CGImage) -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        do { try VNImageRequestHandler(cgImage: image).perform([request]) } catch { return [] }
        let w = Double(image.width), h = Double(image.height)
        return (request.results ?? []).compactMap { obs in
            guard let candidate = obs.topCandidates(1).first else { return nil }
            let b = obs.boundingBox
            return Line(text: candidate.string,
                        rect: CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h))
        }
    }
}

// MARK: - Accessibility

enum AX {
    struct Element {
        let role: String
        let label: String
        let frame: CGRect   // global points
    }

    static let actionableRoles: Set<String> = [
        "AXButton", "AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
        "AXMenuButton", "AXLink", "AXMenuItem", "AXMenuBarItem", "AXComboBox", "AXSlider",
        "AXDisclosureTriangle", "AXIncrementor", "AXColorWell", "AXSegmentedControl"
    ]

    static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        guard let p = attribute(element, kAXPositionAttribute), let s = attribute(element, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    static func label(of element: AXUIElement) -> String {
        for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute,
                     kAXPlaceholderValueAttribute] {
            if let s = attribute(element, name) as? String, !s.isEmpty { return String(s.prefix(80)) }
        }
        return ""
    }

    /// Breadth-first walk of an app's windows, keeping controls that are inside `bounds`.
    static func scan(pid: pid_t, within bounds: CGRect, limit: Int = 200) -> [Element] {
        let app = AXUIElementCreateApplication(pid)
        guard let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        var queue: [(AXUIElement, Int)] = windows.map { ($0, 0) }
        var out: [Element] = []
        var index = 0
        while index < queue.count, out.count < limit, index < 5000 {
            let (element, depth) = queue[index]
            index += 1
            let role = attribute(element, kAXRoleAttribute) as? String ?? ""
            if actionableRoles.contains(role), let f = frame(of: element), f.width > 1, f.height > 1,
               bounds.intersects(f) {
                out.append(Element(role: String(role.dropFirst(2)), label: label(of: element), frame: f))
            }
            if depth < 30, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
                queue.append(contentsOf: children.map { ($0, depth + 1) })
            }
        }
        return out
    }

    /// Moves an app's windows onto the workspace display, shrinking them to fit.
    static func moveWindows(pid: pid_t, into bounds: CGRect) {
        let app = AXUIElementCreateApplication(pid)
        guard let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return }
        for (i, window) in windows.enumerated() {
            var origin = CGPoint(x: bounds.minX + 24 + CGFloat(i * 24), y: bounds.minY + 40 + CGFloat(i * 24))
            if let pos = AXValueCreate(.cgPoint, &origin) {
                AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, pos)
            }
            if let f = frame(of: window), f.width > bounds.width - 48 || f.height > bounds.height - 64 {
                var size = CGSize(width: min(f.width, bounds.width - 48), height: min(f.height, bounds.height - 64))
                if let sz = AXValueCreate(.cgSize, &size) {
                    AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sz)
                }
            }
        }
    }
}

// MARK: - Misc

enum SystemState {
    static var isScreenLocked: Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (dict["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }
}

enum Permissions {
    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }
    static var accessibility: Bool { AXIsProcessTrusted() }

    static func requestScreenRecording() { _ = CGRequestScreenCaptureAccess() }

    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }
}

// MARK: - Touch targeting

/// Moves a finger tap onto the nearest control when it lands just beside one.
enum TouchSnapper {
    static let snapRoles: Set<String> = AX.actionableRoles.union(["AXCell", "AXRow", "AXImage", "AXTab"])
    static let exactRoles: Set<String> = ["AXTextArea", "AXTextField", "AXWebArea", "AXScrollArea", "AXTable",
                                          "AXOutline", "AXList", "AXGroup", "AXSplitGroup", "AXLayoutArea"]

    /// - Parameter radius: how far (in points) a tap may be moved.
    static func snap(_ p: CGPoint, radius: CGFloat = 16) -> CGPoint {
        guard AXIsProcessTrusted() else { return p }
        if let hit = control(at: p) {
            // Already on a control: keep the exact point (text fields and large rows care where you tap).
            _ = hit
            return p
        }
        var best: (point: CGPoint, distance: CGFloat)?
        for r in [radius * 0.4, radius * 0.7, radius] {
            for k in 0..<8 {
                let a = CGFloat(k) * .pi / 4
                let q = CGPoint(x: p.x + r * cos(a), y: p.y + r * sin(a))
                guard let frame = control(at: q) else { continue }
                let target = targetPoint(in: frame, near: p)
                let d = hypot(target.x - p.x, target.y - p.y)
                if d <= radius * 1.2, d < (best?.distance ?? .infinity) { best = (target, d) }
            }
            if best != nil { break }
        }
        return best?.point ?? p
    }

    /// Frame of the snap-able control under `p` (walking up from labels and icons), or nil.
    private static func control(at p: CGPoint) -> CGRect? {
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &element) == .success,
              var current = element else { return nil }
        for _ in 0..<4 {
            let role = AX.attribute(current, kAXRoleAttribute) as? String ?? ""
            if exactRoles.contains(role) { return nil }
            if snapRoles.contains(role), let f = AX.frame(of: current), f.width > 2, f.height > 2 { return f }
            guard let parent = AX.attribute(current, kAXParentAttribute) else { return nil }
            current = parent as! AXUIElement
        }
        return nil
    }

    /// Small controls get clicked in the middle; big ones at the closest point inside them.
    private static func targetPoint(in f: CGRect, near p: CGPoint) -> CGPoint {
        if f.width <= 140 && f.height <= 60 { return CGPoint(x: f.midX, y: f.midY) }
        let inner = f.insetBy(dx: min(6, f.width / 3), dy: min(6, f.height / 3))
        return CGPoint(x: min(max(p.x, inner.minX), inner.maxX), y: min(max(p.y, inner.minY), inner.maxY))
    }
}

// MARK: - Menu bar

/// Reads the frontmost app's menu bar through Accessibility and presses items by path.
enum MenuReader {
    static func read(pid: pid_t, appName: String) -> RemoteMenuBar {
        let app = AXUIElementCreateApplication(pid)
        guard let bar = AX.attribute(app, kAXMenuBarAttribute),
              let tops = AX.attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else {
            return RemoteMenuBar(appName: appName, menus: [])
        }
        var budget = 1500
        var menus: [RemoteMenuItem] = []
        // Index 0 is the Apple menu; leave it out.
        for (i, top) in tops.enumerated() where i > 0 {
            let title = AX.attribute(top, kAXTitleAttribute) as? String ?? ""
            let children = items(of: top, path: [i], depth: 0, budget: &budget)
            menus.append(RemoteMenuItem(path: [i], title: title, enabled: true, checked: false, shortcut: nil,
                                        isSeparator: false, children: children))
        }
        return RemoteMenuBar(appName: appName, menus: menus)
    }

    /// The AXMenu under a menu bar item or a submenu item holds the entries.
    private static func items(of parent: AXUIElement, path: [Int], depth: Int, budget: inout Int) -> [RemoteMenuItem] {
        guard depth < 3, let menu = (AX.attribute(parent, kAXChildrenAttribute) as? [AXUIElement])?.first,
              let entries = AX.attribute(menu, kAXChildrenAttribute) as? [AXUIElement] else { return [] }
        var out: [RemoteMenuItem] = []
        for (i, e) in entries.enumerated() {
            guard budget > 0 else { break }
            budget -= 1
            let title = AX.attribute(e, kAXTitleAttribute) as? String ?? ""
            let enabled = AX.attribute(e, kAXEnabledAttribute) as? Bool ?? true
            let mark = AX.attribute(e, kAXMenuItemMarkCharAttribute) as? String ?? ""
            let hasSubmenu = !((AX.attribute(e, kAXChildrenAttribute) as? [AXUIElement])?.isEmpty ?? true)
            let p = path + [i]
            out.append(RemoteMenuItem(
                path: p, title: title, enabled: enabled, checked: !mark.isEmpty, shortcut: shortcut(of: e),
                isSeparator: title.isEmpty && !hasSubmenu,
                children: hasSubmenu ? items(of: e, path: p, depth: depth + 1, budget: &budget) : nil))
        }
        return out
    }

    private static func shortcut(of e: AXUIElement) -> String? {
        guard let char = AX.attribute(e, kAXMenuItemCmdCharAttribute) as? String, !char.isEmpty else { return nil }
        let mods = (AX.attribute(e, kAXMenuItemCmdModifiersAttribute) as? Int) ?? 0
        var s = ""
        if mods & 4 != 0 { s += "⌃" }
        if mods & 2 != 0 { s += "⌥" }
        if mods & 1 != 0 { s += "⇧" }
        if mods & 8 == 0 { s += "⌘" }
        return s + char
    }

    @discardableResult
    static func press(pid: pid_t, path: [Int]) -> Bool {
        guard let first = path.first else { return false }
        let app = AXUIElementCreateApplication(pid)
        guard let bar = AX.attribute(app, kAXMenuBarAttribute),
              let tops = AX.attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement],
              first < tops.count else { return false }
        var current = tops[first]
        for index in path.dropFirst() {
            guard let menu = (AX.attribute(current, kAXChildrenAttribute) as? [AXUIElement])?.first,
                  let entries = AX.attribute(menu, kAXChildrenAttribute) as? [AXUIElement],
                  index < entries.count else { return false }
            current = entries[index]
        }
        return AXUIElementPerformAction(current, kAXPressAction as CFString) == .success
    }
}

// MARK: - Text focus

/// Tells whether a tap landed in an editable text field.
enum FocusProbe {
    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    /// - Parameters: tap point and display bounds in global points.
    static func check(tap: CGPoint, bounds: CGRect) -> TextFocus {
        guard AXIsProcessTrusted(), bounds.height > 0,
              let focused = AX.attribute(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute) else {
            return TextFocus(focused: false)
        }
        let element = focused as! AXUIElement
        let role = AX.attribute(element, kAXRoleAttribute) as? String ?? ""
        guard textRoles.contains(role), let frame = AX.frame(of: element),
              frame.insetBy(dx: -8, dy: -8).contains(tap) else {
            return TextFocus(focused: false)
        }
        // One-line fields: keep the whole field visible. Big text areas: keep the tapped line visible.
        let keep = frame.height < 80 ? frame.maxY : tap.y + 28
        return TextFocus(focused: true, y: min(max((keep - bounds.minY) / bounds.height, 0), 1))
    }
}

// MARK: - Acting without the pointer

/// Ways for an agent to act on its own display without taking the person's pointer or keyboard.
enum QuietInput {
    static let pressRoles: Set<String> = ["AXButton", "AXCheckBox", "AXRadioButton", "AXLink", "AXMenuButton",
                                          "AXPopUpButton", "AXDisclosureTriangle", "AXMenuItem", "AXMenuBarItem"]

    /// Presses the control at `p` through Accessibility. False when there is nothing pressable there.
    static func press(at p: CGPoint) -> Bool {
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &element) == .success,
              var current = element else { return false }
        for _ in 0..<3 {
            let role = AX.attribute(current, kAXRoleAttribute) as? String ?? ""
            if pressRoles.contains(role) {
                return AXUIElementPerformAction(current, kAXPressAction as CFString) == .success
            }
            guard let parent = AX.attribute(current, kAXParentAttribute) else { return false }
            current = parent as! AXUIElement
        }
        return false
    }

    /// The app that owns the frontmost normal window at `p`.
    static func pid(at p: CGPoint) -> pid_t? {
        guard let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        for info in infos {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: dict as CFDictionary) else { continue }
            if r.contains(p) { return pid }
        }
        return nil
    }
}
