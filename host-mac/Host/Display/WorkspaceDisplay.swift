import AppKit
import ApplicationServices
import CoreGraphics
import IOKit

/// The extra display the viewer and agents work on. It lives as long as this object holds the
/// CGVirtualDisplay; macOS removes the display when it is released.
final class WorkspaceDisplay {
    /// Fabricante de las pantallas virtuales de Atalaya (para no confundirlas con una física).
    static let vendorID: UInt32 = 0xA7A1

    private var display: CGVirtualDisplay?
    private let name: String
    private var serial: UInt32

    init(name: String = "Atalaya Workspace", serial: UInt32 = 1) {
        self.name = name
        self.serial = serial
    }

    private(set) var pixelWidth = 2560
    private(set) var pixelHeight = 1600
    private(set) var refreshRate = 60.0

    /// Upper bound fixed at creation; later resizes must fit inside it.
    /// 6144 allows 4K streams at fractional scales (e.g. 1.75x on TV) to use HiDPI 2x without aspect clipping.
    private let maxPixels = 6144

    var displayID: CGDirectDisplayID { display?.displayID ?? 0 }
    var isActive: Bool { display != nil && displayID != 0 }

    /// Global coordinate rect in points (what CGEvent positions use).
    var bounds: CGRect { CGDisplayBounds(displayID) }

    var screen: NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }
    }

    @discardableResult
    func create(pixelWidth: Int, pixelHeight: Int, refreshRate: Double) -> Bool {
        let descriptor = CGVirtualDisplayDescriptor()
        descriptor.setDispatchQueue(DispatchQueue.main)
        descriptor.name = name
        descriptor.maxPixelsWide = UInt32(maxPixels)
        descriptor.maxPixelsHigh = UInt32(maxPixels)
        // ~220 ppi so macOS treats it as a Retina panel.
        let mmPerPixel = 25.4 / 220.0
        descriptor.sizeInMillimeters = CGSize(width: Double(pixelWidth) * mmPerPixel,
                                              height: Double(pixelHeight) * mmPerPixel)
        descriptor.vendorID = Self.vendorID
        descriptor.productID = 0x0001
        descriptor.terminationHandler = { _, _ in
            hostLog("[Display] virtual display terminated by the system")
        }

        // Si una instancia anterior dejó su pantalla viva (pasa con la Mac bloqueada), el mismo serial choca:
        // probamos con otros seriales en vez de quedarnos sin pantalla.
        var created: CGVirtualDisplay?
        let base = serial
        for attempt in 0..<6 {
            let s = base + UInt32(attempt) * 100
            descriptor.serialNum = s
            if let d = CGVirtualDisplay(descriptor: descriptor) {
                if attempt > 0 { hostLog("[Display] serial \(base) busy; using \(s)") }
                serial = s
                created = d
                break
            }
        }
        guard let newDisplay = created else {
            hostLog("[Display] could not create a virtual display")
            return false
        }
        display = newDisplay
        return resize(pixelWidth: pixelWidth, pixelHeight: pixelHeight, refreshRate: refreshRate)
    }

    /// Kept for the initial display: Retina at half the pixel size.
    @discardableResult
    func resize(pixelWidth: Int, pixelHeight: Int, refreshRate: Double) -> Bool {
        configure(pointWidth: pixelWidth / 2, pointHeight: pixelHeight / 2, hiDPI: true, refreshRate: refreshRate)
    }

    /// Sets the display's size in points. With hiDPI macOS renders it at 2x (pixels = points x 2).
    /// Point sizes are made even; an odd one makes macOS refuse the HiDPI mode.
    @discardableResult
    func configure(pointWidth: Int, pointHeight: Int, hiDPI: Bool, refreshRate: Double) -> Bool {
        guard let display else { return false }
        let safeW = max(320, pointWidth)
        let safeH = max(240, pointHeight)
        let canHiDPI = hiDPI && safeW * 2 <= maxPixels && safeH * 2 <= maxPixels
        if canHiDPI, applyMode(display: display, pointWidth: safeW, pointHeight: safeH, hiDPI: true, refreshRate: refreshRate) {
            return true
        }
        return applyMode(display: display, pointWidth: safeW, pointHeight: safeH, hiDPI: false, refreshRate: refreshRate)
    }

    private func applyMode(display: CGVirtualDisplay, pointWidth: Int, pointHeight: Int, hiDPI: Bool, refreshRate: Double) -> Bool {
        let factor = hiDPI ? 2 : 1
        let maxPoints = maxPixels / factor
        let clampScale = min(Double(maxPoints) / Double(max(1, pointWidth)),
                             Double(maxPoints) / Double(max(1, pointHeight)),
                             1.0)
        let pw = max(320, Int((Double(pointWidth) * clampScale).rounded()) & ~1)
        let ph = max(240, Int((Double(pointHeight) * clampScale).rounded()) & ~1)
        let settings = CGVirtualDisplaySettings()
        settings.hiDPI = hiDPI ? 1 : 0
        var modes = [CGVirtualDisplayMode(width: UInt32(pw), height: UInt32(ph), refreshRate: refreshRate)]
        if Int(refreshRate.rounded()) != 60 {
            modes.append(CGVirtualDisplayMode(width: UInt32(pw), height: UInt32(ph), refreshRate: 60))
        }
        settings.modes = modes
        let ok = display.apply(settings)
        if ok {
            pixelWidth = pw * factor
            pixelHeight = ph * factor
            self.refreshRate = refreshRate
            hostLog("[Display] id \(display.displayID) now \(pw)x\(ph) pt @\(factor)x, \(refreshRate) Hz")
        } else {
            hostLog("[Display] applySettings failed for \(pw)x\(ph) pt @\(factor)x")
        }
        return ok
    }

    /// The part of the display apps should use: below its menu bar, beside any Dock. Global CG coordinates.
    var usableFrame: CGRect {
        let b = bounds
        guard let screen else { return b }
        let f = screen.frame, v = screen.visibleFrame
        return CGRect(x: b.minX + (v.minX - f.minX), y: b.minY + (f.maxY - v.maxY), width: v.width, height: v.height)
    }

    func destroy() {
        display = nil
    }
}

/// Makes windows on the workspace display fill it, like apps on a phone.
/// Polls once a second; leaves a window alone while a mouse button is down or if the app refuses the size.
final class WindowFitter {
    var enabled = UserDefaults.standard.object(forKey: "autoFitWindows") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enabled, forKey: "autoFitWindows") }
    }
    private let display: WorkspaceDisplay
    private var timer: Timer?
    /// Frame a window settled at after we resized it, keyed by window hash: if it stays there, the app has a
    /// size limit and we stop insisting.
    private var settled: [UInt: CGRect] = [:]
    /// Where a window was on the Mac's own screen before it was brought to the workspace display.
    private var originals: [UInt: CGRect] = [:]

    init(display: WorkspaceDisplay) {
        self.display = display
    }

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.tick() }
    }

    func resetSettled() {
        settled.removeAll()
    }

    func windowTitle(for pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        let main = AX.attribute(app, kAXMainWindowAttribute)
        let first = (AX.attribute(app, kAXWindowsAttribute) as? [AXUIElement])?.first
        guard let window = (main.map { $0 as! AXUIElement }) ?? first else { return nil }
        guard let title = AX.attribute(window, kAXTitleAttribute) as? String, !title.isEmpty else { return nil }
        return title
    }

    private func tick() {
        guard enabled, display.isActive, AXIsProcessTrusted(), NSEvent.pressedMouseButtons == 0 else { return }
        let bounds = display.bounds
        for pid in pidsWithWindows(in: bounds) { fit(pid: pid, bounds: bounds) }
    }

    func pidsWithWindows(in bounds: CGRect) -> Set<pid_t> {
        guard let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        var pids = Set<pid_t>()
        let me = getpid()
        for info in infos {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: dict as CFDictionary) else { continue }
            if bounds.contains(CGPoint(x: r.midX, y: r.midY)) { pids.insert(pid) }
        }
        return pids
    }

    private func fit(pid: pid_t, bounds: CGRect) {
        let target = display.usableFrame
        let app = AXUIElementCreateApplication(pid)
        guard let windows = AX.attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return }
        for w in windows {
            guard (AX.attribute(w, kAXSubroleAttribute) as? String) == "AXStandardWindow",
                  (AX.attribute(w, "AXFullScreen") as? Bool) != true,
                  let f = AX.frame(of: w), bounds.contains(CGPoint(x: f.midX, y: f.midY)) else { continue }
            if Self.close(f, target) { continue }
            let key = UInt(CFHash(w))
            if let s = settled[key], Self.close(f, s) { continue }
            Self.setFrame(w, target)
            settled[key] = AX.frame(of: w) ?? target
        }
    }

    /// Moves an app's main window onto the workspace display, fills it (when autoFit is enabled) and brings it forward.
    @discardableResult
    func bringToWorkspace(pid: pid_t) -> Bool {
        guard display.isActive, AXIsProcessTrusted() else { return false }
        let targetBounds = display.usableFrame
        let app = AXUIElementCreateApplication(pid)
        let windows = (AX.attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        let main = AX.attribute(app, kAXMainWindowAttribute).map { $0 as! AXUIElement }
        let focused = AX.attribute(app, kAXFocusedWindowAttribute).map { $0 as! AXUIElement }
        let standard = windows.first { (AX.attribute($0, kAXSubroleAttribute) as? String) == "AXStandardWindow" }
        guard let window = main ?? focused ?? standard ?? windows.first else { return false }

        if (AX.attribute(window, kAXMinimizedAttribute) as? Bool) == true {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }

        let currentFrame = AX.frame(of: window)
        if let f = currentFrame, !display.bounds.contains(CGPoint(x: f.midX, y: f.midY)) {
            originals[UInt(CFHash(window))] = f
        }

        let targetRect: CGRect
        if enabled {
            targetRect = targetBounds
        } else if let f = currentFrame {
            let w = min(max(f.width, 320), targetBounds.width)
            let h = min(max(f.height, 240), targetBounds.height)
            let x = targetBounds.minX + max(0, (targetBounds.width - w) * 0.5)
            let y = targetBounds.minY + max(0, (targetBounds.height - h) * 0.5)
            targetRect = CGRect(x: x, y: y, width: w, height: h)
        } else {
            targetRect = targetBounds
        }

        Self.setFrame(window, targetRect)
        settled[UInt(CFHash(window))] = AX.frame(of: window) ?? targetRect
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        return true
    }

    /// Moves every window on the workspace display back to the Mac's own screen: to where it was before,
    /// or to a comfortable size near the top left. Does nothing on a Mac with no screen of its own.
    func returnWindowsToMainDisplay() {
        let mainID = CGMainDisplayID()
        guard display.isActive, mainID != display.displayID, AXIsProcessTrusted() else { return }
        let bounds = display.bounds
        let main = CGDisplayBounds(mainID)
        var moved = 0
        for pid in pidsWithWindows(in: bounds) {
            let app = AXUIElementCreateApplication(pid)
            guard let windows = AX.attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { continue }
            for w in windows {
                guard let f = AX.frame(of: w), bounds.contains(CGPoint(x: f.midX, y: f.midY)) else { continue }
                let key = UInt(CFHash(w))
                var target = originals[key] ?? .zero
                if target.isEmpty || !main.contains(CGPoint(x: target.midX, y: target.midY)) {
                    let step = CGFloat(moved % 8) * 26
                    target = CGRect(x: main.minX + 70 + step, y: main.minY + 60 + step,
                                    width: min(main.width - 160, 1200), height: min(main.height - 160, 800))
                }
                Self.setFrame(w, target)
                settled[key] = nil
                originals[key] = nil
                moved += 1
            }
        }
        hostLog("[Fit] returned \(moved) window(s) to the Mac's screen")
    }

    static func setFrame(_ w: AXUIElement, _ r: CGRect) {
        var origin = r.origin
        var size = r.size
        if let p = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, p) }
        if let s = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, s) }
        // Some apps clamp the position while the old size still overflows; set it again.
        if let p = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, p) }
    }

    static func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 3 && abs(a.minY - b.minY) < 3 && abs(a.width - b.width) < 3 && abs(a.height - b.height) < 3
    }
}

/// Cuida que una tele o monitor conectado por HDMI no se quede sin imagen por culpa de la pantalla virtual.
///
/// Pasó con una tele por HDMI: la tele se cambió de entrada, y al volver al HDMI de la Mac macOS ya no la puso en línea
/// mientras existía la pantalla virtual de Atalaya (el puerto decía "conectado", pero CoreGraphics solo veía
/// "Atalaya Workspace"; ni desconectar el cable la traía). Cerrar y abrir Atalaya sí. Este vigilante hace lo mismo
/// solo: si el puerto HDMI tiene algo conectado y no hay ninguna pantalla física en línea durante 20 s, pide
/// rehacer la pantalla virtual. Lo intenta a lo más tres veces (a 1, 5 y 30 min) hasta que la tele aparece o se
/// desconecta, para no interrumpir el video en vano si la tele está apagada en esa entrada.
final class PhysicalDisplayWatch {
    /// Rehace la pantalla virtual; devuelve false si ahora no se puede (un agente la está usando).
    var recreate: () -> Bool = { false }
    /// Pantallas de Atalaya que no cuentan como físicas.
    var virtualIDs: () -> Set<CGDirectDisplayID> = { [] }

    private var timer: Timer?
    private var stuckSince: Date?
    private var attempts = 0
    private var nextTry = Date.distantPast
    private static let backoff: [TimeInterval] = [60, 300, 1800]

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        Self.unmirror(virtualIDs())
        let plugged = Self.hdmiConnected()
        let online = Self.physicalDisplayOnline(excluding: virtualIDs())
        guard plugged, !online else {
            if attempts > 0, online { hostLog("[Display] la pantalla física volvió en línea") }
            if online || !plugged { attempts = 0; nextTry = .distantPast }
            stuckSince = nil
            return
        }
        let now = Date()
        if stuckSince == nil {
            stuckSince = now
            hostLog("[Display] hay algo conectado al HDMI pero ninguna pantalla física en línea")
        }
        guard let since = stuckSince, now.timeIntervalSince(since) >= 20,
              attempts < Self.backoff.count, now >= nextTry else { return }
        guard recreate() else { return }
        nextTry = now.addingTimeInterval(Self.backoff[attempts])
        attempts += 1
        hostLog("[Display] rehice la pantalla virtual para que macOS levante el HDMI (intento \(attempts))")
    }

    /// Saca las pantallas de Atalaya de cualquier espejo. Al rehacer la pantalla virtual macOS a veces la
    /// pone en espejo con la tele: la tele baja a 1080p y el visor ve la tele en vez de su propio escritorio.
    static func unmirror(_ virtual: Set<CGDirectDisplayID>) {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return }
        let online = Array(ids.prefix(Int(count)))
        let tangled = online.filter { id in
            let master = CGDisplayMirrorsDisplay(id)
            return master != kCGNullDirectDisplay && (virtual.contains(id) || virtual.contains(master))
        }
        guard !tangled.isEmpty else { return }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return }
        for id in tangled { CGConfigureDisplayMirrorOfDisplay(config, id, kCGNullDirectDisplay) }
        let result = CGCompleteDisplayConfiguration(config, .permanently)
        hostLog("[Display] quité el espejo de \(tangled) (\(result.rawValue))")
    }

    /// El puerto HDMI de la Mac tiene algo conectado (`AppleHDMIPortController`, `ConnectionActive`).
    static func hdmiConnected() -> Bool {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleHDMIPortController"),
                                           &iterator) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }
        var found = false
        while case let service = IOIteratorNext(iterator), service != 0 {
            let value = IORegistryEntryCreateCFProperty(service, "ConnectionActive" as CFString,
                                                        kCFAllocatorDefault, 0)?.takeRetainedValue()
            if (value as? Bool) == true { found = true }
            IOObjectRelease(service)
        }
        return found
    }

    /// Alguna pantalla en línea que no sea de Atalaya.
    static func physicalDisplayOnline(excluding virtual: Set<CGDirectDisplayID>) -> Bool {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return true }
        return ids.prefix(Int(count)).contains { id in
            !virtual.contains(id) && CGDisplayVendorNumber(id) != WorkspaceDisplay.vendorID
        }
    }
}
