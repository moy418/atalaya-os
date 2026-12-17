import AppKit
import ServiceManagement
import UserNotifications
import AtalayaKit

/// Menús de la app al frente, lista de apps abiertas e instaladas, y abrir/enfocar apps en la pantalla del visor.
extension HostController {
    // MARK: Menus

    /// The app whose menus the viewer sees: the active one.
    func menuBar() -> RemoteMenuBar {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else {
            return RemoteMenuBar(appName: "", menus: [])
        }
        return MenuReader.read(pid: app.processIdentifier, appName: app.localizedName ?? "App")
    }

    func pickMenu(path: [Int]) {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let ok = MenuReader.press(pid: app.processIdentifier, path: path)
        hostLog("[Menu] \(app.localizedName ?? "?") \(path) -> \(ok ? "ok" : "failed")")
    }

    // MARK: App switcher

    func appList() -> AppList {
        let onWorkspace = activeWorkspaceMode ? fitter.pidsWithWindows(in: display.bounds) : Set<pid_t>()
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
            .map { app -> RemoteApp in
                let iconImage = app.bundleURL.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? app.icon
                let cacheKey = app.bundleURL?.path ?? app.bundleIdentifier
                let iconData = iconImage.flatMap { self.pngIcon($0, cacheKey: cacheKey) }
                let pid = app.processIdentifier
                return RemoteApp(
                    id: pid,
                    name: app.localizedName ?? "App",
                    icon: iconData,
                    onWorkspace: onWorkspace.contains(pid),
                    title: fitter.windowTitle(for: pid)
                )
            }
            .sorted { a, b in
                if a.onWorkspace != b.onWorkspace { return a.onWorkspace && !b.onWorkspace }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        return AppList(apps: apps)
    }

    /// Every app in the usual Applications folders, for the viewer's app drawer.
    func installedApps() -> InstalledApps {
        if let c = installedCache, Date().timeIntervalSince(c.at) < 300 { return c.apps }
        let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                    "/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        var seen = Set<String>()
        var out: [InstalledApp] = []
        let fm = FileManager.default
        for dir in dirs {
            for file in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where file.hasSuffix(".app") {
                let path = dir + "/" + file
                var name = fm.displayName(atPath: path)
                if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
                guard seen.insert(name).inserted else { continue }
                let icon = self.pngIcon(NSWorkspace.shared.icon(forFile: path), cacheKey: path)
                out.append(InstalledApp(id: path, name: name, icon: icon))
            }
        }
        out.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let apps = InstalledApps(apps: out)
        installedCache = (apps, Date())
        return apps
    }

    /// Opens an app from the drawer and brings its window onto the device's screen when in workspace mode.
    func launchApp(path: String) {
        guard installedApps().apps.contains(where: { $0.id == path }) else { return }
        let moveToWorkspace = activeWorkspaceMode
        if moveToWorkspace {
            let b = display.bounds
            if b.width > 0, b.height > 0 {
                injector.move(to: CGPoint(x: b.midX, y: b.midY))
            }
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: config) { [weak self] app, error in
            guard let pid = app?.processIdentifier else {
                hostLog("[Apps] could not open \(path): \(error?.localizedDescription ?? "?")")
                return
            }
            guard moveToWorkspace else { return }
            self?.scheduleBringToWorkspace(pid: pid, delays: [0.25, 0.7, 1.5, 2.5, 4.0])
        }
    }

    func focusApp(pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        let moveToWorkspace = activeWorkspaceMode
        if moveToWorkspace {
            let b = display.bounds
            if b.width > 0, b.height > 0 {
                injector.move(to: CGPoint(x: b.midX, y: b.midY))
            }
        }
        app.activate()
        guard moveToWorkspace else {
            if (AX.attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement])?.isEmpty ?? true,
               let url = app.bundleURL {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(),
                                                   completionHandler: nil)
            }
            return
        }

        _ = fitter.bringToWorkspace(pid: pid)
        // An app with no open window makes one when reopened; catch it a moment later.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.activeWorkspaceMode else { return }
            if (AX.attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement])?.isEmpty ?? true,
               let url = app.bundleURL {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(),
                                                   completionHandler: nil)
            }
            self.scheduleBringToWorkspace(pid: pid, delays: [0.25, 0.8, 1.6])
        }
    }

    private func scheduleBringToWorkspace(pid: pid_t, delays: [TimeInterval]) {
        for delay in delays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.activeWorkspaceMode else { return }
                let moved = self.fitter.bringToWorkspace(pid: pid)
                if moved, let app = NSRunningApplication(processIdentifier: pid) {
                    app.activate()
                }
            }
        }
    }

    private func pngIcon(_ image: NSImage, cacheKey: String?) -> Data? {
        if let cacheKey, let cached = iconCacheLock.withLock({ iconCache[cacheKey] }) {
            return cached
        }
        let size = 128
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: size, height: size)
        NSGraphicsContext.saveGraphicsState()
        let ctx = NSGraphicsContext(bitmapImageRep: rep)
        ctx?.imageInterpolation = .high
        NSGraphicsContext.current = ctx
        image.draw(in: NSRect(x: 0, y: 0, width: size, height: size), from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else { return nil }
        if let cacheKey {
            iconCacheLock.withLock {
                if iconCache.count >= 512 { iconCache.removeAll(keepingCapacity: true) }
                iconCache[cacheKey] = data
            }
        }
        return data
    }
}
