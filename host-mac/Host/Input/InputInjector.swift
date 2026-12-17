import AppKit
import Foundation
import CoreGraphics
import AtalayaKit

/// Posts synthetic mouse and keyboard events. Needs the Accessibility permission.
final class InputInjector {
    private let source = CGEventSource(stateID: .hidSystemState)
    private let lock = NSLock()
    private let displayBounds: () -> CGRect

    private var buttonsDown = Set<MouseButton>()
    private var lastCursorPoint: CGPoint?
    private var lastClickTime: TimeInterval = 0
    private var lastClickPoint: CGPoint = .zero
    private var lastClickButton: MouseButton?
    private var trackedClickCount = 1

    private var scrollRemainderX = 0.0
    private var scrollRemainderY = 0.0
    private var lastScrollTime: TimeInterval = 0

    private var heldModifierCodes = Set<CGKeyCode>()
    private var heldModifiers: CGEventFlags = []
    private var pressedKeys = Set<CGKeyCode>()

    init(displayBounds: @escaping () -> CGRect) {
        self.displayBounds = displayBounds
    }

    /// Normalized (0...1) -> global points on the active display.
    func point(nx: Double, ny: Double) -> CGPoint {
        let b = displayBounds()
        guard b.width > 1, b.height > 1 else { return b.origin }
        let x = min(max(nx, 0), 1), y = min(max(ny, 0), 1)
        return CGPoint(x: b.minX + x * (b.width - 1), y: b.minY + y * (b.height - 1))
    }

    // MARK: Viewer events

    func handle(_ event: InputEvent) {
        switch event {
        case .pointerMove(let x, let y):
            move(to: point(nx: x, ny: y))
        case .pointerButton(let x, let y, let button, let down, let clickCount):
            self.button(button, down: down, at: point(nx: x, ny: y), clickCount: clickCount)
        case .scroll(let x, let y, let dx, let dy):
            let b = displayBounds()
            scroll(at: point(nx: x, ny: y), dx: dx * b.width, dy: dy * b.height)
        case .key(let code, let down, let modifiers):
            key(CGKeyCode(code), down: down, flags: KeyMap.flags(modifiers))
        case .text(let s):
            type(s)
        case .tap(let x, let y, let button, let count):
            let p = TouchSnapper.snap(point(nx: x, ny: y))
            click(at: p, button: button, count: count)
        }
    }

    // MARK: Pointer

    func move(to p: CGPoint) {
        let state = lock.withLock { () -> (CGEventType, CGMouseButton, Int64, Int64, CGEventFlags) in
            let type: CGEventType
            let cgButton: CGMouseButton
            if buttonsDown.contains(.left) { type = .leftMouseDragged; cgButton = .left }
            else if buttonsDown.contains(.right) { type = .rightMouseDragged; cgButton = .right }
            else if buttonsDown.contains(.middle) { type = .otherMouseDragged; cgButton = .center }
            else { type = .mouseMoved; cgButton = .left }

            let prev = lastCursorPoint ?? p
            let dx = Int64((p.x - prev.x).rounded())
            let dy = Int64((p.y - prev.y).rounded())
            lastCursorPoint = p
            return (type, cgButton, dx, dy, heldModifiers)
        }

        guard let e = CGEvent(mouseEventSource: source, mouseType: state.0, mouseCursorPosition: p, mouseButton: state.1) else {
            return
        }
        e.setIntegerValueField(.mouseEventDeltaX, value: state.2)
        e.setIntegerValueField(.mouseEventDeltaY, value: state.3)
        e.setIntegerValueField(.mouseEventButtonNumber, value: Int64(state.1.rawValue))
        e.flags = state.4
        e.post(tap: .cghidEventTap)
    }

    func button(_ b: MouseButton, down: Bool, at p: CGPoint, clickCount: Int = 1) {
        let shouldMoveFirst = lock.withLock { () -> Bool in
            guard down, buttonsDown.isEmpty else { return false }
            if let prev = lastCursorPoint, hypot(p.x - prev.x, p.y - prev.y) < 0.5 { return false }
            return true
        }
        if shouldMoveFirst {
            move(to: p)
        }

        let type: CGEventType
        let cgButton: CGMouseButton
        switch b {
        case .left: type = down ? .leftMouseDown : .leftMouseUp; cgButton = .left
        case .right: type = down ? .rightMouseDown : .rightMouseUp; cgButton = .right
        case .middle: type = down ? .otherMouseDown : .otherMouseUp; cgButton = .center
        }

        let now = ProcessInfo.processInfo.systemUptime
        let doubleClickWindow = max(NSEvent.doubleClickInterval, 0.35)

        let (resolvedClickCount, flags) = lock.withLock { () -> (Int, CGEventFlags) in
            lastCursorPoint = p
            if down {
                buttonsDown.insert(b)
                if clickCount > 1 {
                    trackedClickCount = clickCount
                } else if lastClickButton == b,
                          (now - lastClickTime) <= doubleClickWindow,
                          hypot(p.x - lastClickPoint.x, p.y - lastClickPoint.y) <= 5.0 {
                    trackedClickCount = min(trackedClickCount + 1, 3)
                } else {
                    trackedClickCount = 1
                }
                lastClickTime = now
                lastClickPoint = p
                lastClickButton = b
                return (trackedClickCount, heldModifiers)
            } else {
                buttonsDown.remove(b)
                let count = clickCount > 1 ? clickCount : max(1, trackedClickCount)
                return (count, heldModifiers)
            }
        }

        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: cgButton) else {
            return
        }
        e.setIntegerValueField(.mouseEventButtonNumber, value: Int64(cgButton.rawValue))
        e.setIntegerValueField(.mouseEventClickState, value: Int64(max(1, resolvedClickCount)))
        e.flags = flags
        e.post(tap: .cghidEventTap)
    }

    func click(at p: CGPoint, button b: MouseButton = .left, count: Int = 1) {
        move(to: p)
        usleep(15_000)
        for i in 1...max(1, count) {
            button(b, down: true, at: p, clickCount: i)
            usleep(8_000)
            button(b, down: false, at: p, clickCount: i)
            if i < count { usleep(60_000) }
        }
    }

    func drag(from a: CGPoint, to b: CGPoint, steps: Int = 24) {
        move(to: a)
        usleep(20_000)
        button(.left, down: true, at: a)
        usleep(40_000)
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            move(to: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            usleep(8_000)
        }
        usleep(30_000)
        button(.left, down: false, at: b)
    }

    /// dx/dy in points; dy > 0 reveals content further down.
    func scroll(at p: CGPoint, dx: Double, dy: Double) {
        move(to: p)
        let now = ProcessInfo.processInfo.systemUptime
        let (wheel1, wheel2, flags) = lock.withLock { () -> (Int32, Int32, CGEventFlags) in
            if (now - lastScrollTime) > 0.3 {
                scrollRemainderX = 0
                scrollRemainderY = 0
            }
            lastScrollTime = now

            if (dx > 0 && scrollRemainderX < 0) || (dx < 0 && scrollRemainderX > 0) { scrollRemainderX = 0 }
            if (dy > 0 && scrollRemainderY < 0) || (dy < 0 && scrollRemainderY > 0) { scrollRemainderY = 0 }

            let totalX = -dx + scrollRemainderX
            let totalY = -dy + scrollRemainderY
            let ix = Int32(totalX.rounded(.towardZero))
            let iy = Int32(totalY.rounded(.towardZero))
            scrollRemainderX = totalX - Double(ix)
            scrollRemainderY = totalY - Double(iy)
            return (iy, ix, heldModifiers)
        }

        guard wheel1 != 0 || wheel2 != 0 else { return }
        guard let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                              wheel1: wheel1, wheel2: wheel2, wheel3: 0) else { return }
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(wheel1))
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(wheel2))
        e.location = p
        e.flags = flags
        e.post(tap: .cghidEventTap)
    }

    // MARK: Keyboard

    /// With `pid`, the event goes straight to that app, whichever app has the person's keyboard.
    func key(_ code: CGKeyCode, down: Bool, flags: CGEventFlags = [], pid: pid_t? = nil) {
        if Self.modifierMask(for: code) != nil {
            let combinedFlags = lock.withLock { () -> CGEventFlags in
                if down {
                    heldModifierCodes.insert(code)
                } else {
                    heldModifierCodes.remove(code)
                }
                heldModifiers = Self.computeModifierFlags(from: heldModifierCodes)
                return flags.union(heldModifiers)
            }
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
            e.type = .flagsChanged
            e.flags = combinedFlags
            post(e, pid: pid)
            return
        }

        let effectiveFlags = lock.withLock { () -> CGEventFlags in
            if pid == nil {
                if down { pressedKeys.insert(code) } else { pressedKeys.remove(code) }
                return flags.union(heldModifiers)
            }
            return flags
        }
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        e.flags = effectiveFlags
        post(e, pid: pid)
    }

    func tap(_ code: CGKeyCode, flags: CGEventFlags = [], pid: pid_t? = nil) {
        key(code, down: true, flags: flags, pid: pid)
        usleep(6_000)
        key(code, down: false, flags: flags, pid: pid)
    }

    private func post(_ e: CGEvent, pid: pid_t?) {
        if let pid { e.postToPid(pid) } else { e.post(tap: .cghidEventTap) }
    }

    /// Types arbitrary Unicode text; newline and tab press their keys.
    func type(_ text: String, pid: pid_t? = nil) {
        for ch in text {
            if ch == "\n" || ch == "\r" || ch == "\r\n" { tap(36, pid: pid); usleep(4_000); continue }
            if ch == "\t" { tap(48, pid: pid); usleep(4_000); continue }
            let units = Array(String(ch).utf16)
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                e.flags = []
                e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                post(e, pid: pid)
            }
            usleep(4_000)
        }
    }

    func releaseAll() {
        let p = lock.withLock { lastCursorPoint } ?? CGEvent(source: nil)?.location ?? .zero
        let (buttons, keys, hadMods) = lock.withLock { () -> (Set<MouseButton>, Set<CGKeyCode>, Bool) in
            let b = buttonsDown
            let k = pressedKeys
            let m = !heldModifierCodes.isEmpty || !heldModifiers.isEmpty
            pressedKeys.removeAll()
            heldModifierCodes.removeAll()
            heldModifiers = []
            return (b, k, m)
        }
        for b in buttons { button(b, down: false, at: p) }
        for code in keys {
            if let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) {
                e.flags = []
                e.post(tap: .cghidEventTap)
            }
        }
        if hadMods, let e = CGEvent(keyboardEventSource: source, virtualKey: 56, keyDown: false) {
            e.type = .flagsChanged
            e.flags = []
            e.post(tap: .cghidEventTap)
        }
    }

    // MARK: Modifier helpers

    private static func modifierMask(for code: CGKeyCode) -> CGEventFlags? {
        switch code {
        case 54, 55: return .maskCommand
        case 56, 60: return .maskShift
        case 58, 61: return .maskAlternate
        case 59, 62: return .maskControl
        case 57: return .maskAlphaShift
        case 63: return .maskSecondaryFn
        default: return nil
        }
    }

    private static func computeModifierFlags(from codes: Set<CGKeyCode>) -> CGEventFlags {
        var flags: CGEventFlags = []
        for code in codes {
            if let mask = modifierMask(for: code) {
                flags.insert(mask)
            }
        }
        return flags
    }
}
