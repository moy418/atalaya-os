import AppKit
import ServiceManagement
import UserNotifications
import AtalayaKit

/// Wires the pieces together: display, capture, audio, input, viewer connections, agents.
final class HostController {
    static let shared = HostController()

    let state = AppState()
    let display = WorkspaceDisplay()
    private let physicalWatch = PhysicalDisplayWatch()
    let streamer = ScreenStreamer()
    let pairing = PairingStore()
    let arbiter = ControlArbiter()
    let overlay = AgentOverlay()
    let pairingWindow = PairingWindow()
    let log = ActionLog()
    /// La voz del micrófono del visor, hacia el driver "Micrófono de Atalaya".
    let micSink = MicSink()
    lazy var fitter = WindowFitter(display: display)
    lazy var injector = InputInjector(displayBounds: { [unowned self] in self.activeDisplayBounds() })

    /// The agent's own display, alive while an agent has control (if enabled in the menu).
    var agentDisplay: WorkspaceDisplay?
    /// Where agent tools look and act: its own display, or the shared workspace.
    var agentTarget: WorkspaceDisplay {
        if let a = agentDisplay, a.isActive { return a }
        return display
    }
    var agentOwnDisplayEnabled = UserDefaults.standard.object(forKey: "agentOwnDisplay") as? Bool ?? true
    var trustTailnetEnabled = UserDefaults.standard.object(forKey: "trustTailnet") as? Bool ?? false   // public default: always ask for the code
    /// Viewers see the Mac's real screen (the one the Deck and the physical mouse move) whenever one is online;
    /// the separate workspace display is only used when the Mac has no screen of its own.
    var mirrorRealScreenEnabled = UserDefaults.standard.object(forKey: "mirrorRealScreen") as? Bool ?? false   // public default: a virtual display sized to the viewer
    /// The viewer is looking at the agent's display instead of the workspace.
    var watchingAgent = false
    var viewerPixelSize = (width: 0, height: 0)
    var viewerFPS = 60
    private var viewerDensity = 2.0
    private var workspaceScaleOverride: Double?
    private var appliedWorkspaceScale = 2.0
    var activeWorkspaceMode = true
    private var mirrorDisplayID: CGDirectDisplayID?

    private var returnWindowsWork: DispatchWorkItem?
    lazy var server = HostServer(controller: self)
    lazy var mcp = MCPServer(controller: self)

    private let viewerLock = NSLock()
    private weak var _viewer: HostSession?
    var viewer: HostSession? { viewerLock.withLock { _viewer } }
    private(set) var viewerName: String?
    /// Keeps the Mac (and its display) awake while Atalaya hosts, so the workspace stays reachable.
    private var awakeActivity: NSObjectProtocol?

    let pendingCodesLock = NSLock()
    var pendingCodes: [Data: (code: String, expiresAt: Date)] = [:]

    let iconCacheLock = NSLock()
    var iconCache: [String: Data] = [:]
    var installedCache: (apps: InstalledApps, at: Date)?

    var pairingCodeFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Atalaya OS/pairing-code.txt")
    }

    // MARK: Launch

    func start() {
        awakeActivity = ProcessInfo.processInfo.beginActivity(
            options: [.idleSystemSleepDisabled, .idleDisplaySleepDisabled, .userInitiated],
            reason: "Atalaya is hosting the workspace display")
        if !Permissions.screenRecording { Permissions.requestScreenRecording() }
        if !Permissions.accessibility { Permissions.requestAccessibility() }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        display.create(pixelWidth: 2560, pixelHeight: 1600, refreshRate: 60)

        streamer.onPacket = { [weak self] packet in self?.viewer?.framed.sendVideo(packet) }
        streamer.onAudioPacket = { [weak self] packet in
            guard let self, let v = self.viewer, v.audioEnabled else { return }
            v.framed.sendAudio(packet)
        }
        arbiter.askPermission = { [weak self] request in self?.askPermission(request) }
        arbiter.onChange = { [weak self] s in self?.agentStateChanged(s) }
        pairing.onChange = { [weak self] in self?.refreshState() }
        log.onAppend = { [weak self] lines in
            self?.state.recentActions = lines
            self?.viewer?.framed.send(.agentActivity, json: AgentActivity(lines: Array(lines.suffix(8))))
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.sendFrontApp() }

        server.start()
        mcp.start()
        fitter.start()
        state.autoFit = fitter.enabled
        state.agentOwnDisplay = agentOwnDisplayEnabled
        state.mirrorRealScreen = mirrorRealScreenEnabled
        state.trustTailnet = trustTailnetEnabled
        state.mcpURL = mcp.url
        state.mcpCommand = mcp.claudeCodeCommand
        refreshState()

        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self else { return }
            let screens = NSScreen.screens.map { "\($0.localizedName) \(Int($0.frame.width))x\(Int($0.frame.height)) @\($0.backingScaleFactor)x" }
            hostLog("[Diag] display \(self.display.displayID) bounds \(self.display.bounds); screens: \(screens)")
            hostLog("[Diag] screenRecording=\(Permissions.screenRecording) accessibility=\(Permissions.accessibility) mcp=\(self.mcp.url)")
        }

        physicalWatch.virtualIDs = { [weak self] in self?.excludedVirtualIDs() ?? [] }
        physicalWatch.recreate = { [weak self] in self?.recreateWorkspaceDisplay() ?? false }
        physicalWatch.start()

        // Re-check permissions now and then; the person grants them in System Settings.
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refreshState() }
    }

    func refreshState() {
        let loginStatus = SMAppService.mainApp.status
        DispatchQueue.main.async {
            self.state.pairedDevices = self.pairing.devices
            self.state.pairingLocked = self.pairing.lockedOut
            self.state.screenRecordingOK = Permissions.screenRecording
            self.state.accessibilityOK = Permissions.accessibility
            self.state.openAtLogin = (loginStatus == .enabled)
            self.state.openAtLoginNeedsApproval = (loginStatus == .requiresApproval)
        }
    }

    // MARK: Display helpers

    func activeDisplayBounds() -> CGRect {
        if watchingAgent { return agentTarget.bounds }
        if activeWorkspaceMode { return display.bounds }
        if let mid = mirrorDisplayID { return CGDisplayBounds(mid) }
        return display.bounds
    }

    /// Quita la pantalla virtual y la vuelve a poner (lo que hacía cerrar y abrir Atalaya), para que macOS
    /// levante una tele conectada por HDMI que se quedó sin imagen. No lo hace si un agente la está usando.
    private func recreateWorkspaceDisplay() -> Bool {
        guard arbiter.mode == .none, agentDisplay == nil else { return false }
        display.destroy()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            if !self.display.isActive { self.display.create(pixelWidth: 2560, pixelHeight: 1600, refreshRate: 60) }
            if let v = self.viewer {
                self.configureStream(for: v, pixelWidth: self.viewerPixelSize.width,
                                     pixelHeight: self.viewerPixelSize.height, sendAgentState: false)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                PhysicalDisplayWatch.unmirror(self.excludedVirtualIDs())
                let screens = NSScreen.screens.map { "\($0.localizedName) \(Int($0.frame.width))x\(Int($0.frame.height))" }
                hostLog("[Display] después de rehacerla: \(screens)")
            }
        }
        return true
    }

    private func excludedVirtualIDs() -> Set<CGDirectDisplayID> {
        var ids = Set<CGDirectDisplayID>()
        if display.displayID != 0 { ids.insert(display.displayID) }
        if let a = agentDisplay, a.displayID != 0 { ids.insert(a.displayID) }
        return ids
    }

    // MARK: Viewer

    func viewerConnected(_ session: HostSession, hello: Hello) {
        viewerLock.withLock { _viewer = session }
        returnWindowsWork?.cancel()
        viewerName = hello.deviceName
        viewerFPS = min(max(hello.maxFPS, 30), 120)
        viewerDensity = hello.density ?? 2.0
        viewerPixelSize = (hello.screenPixelWidth, hello.screenPixelHeight)
        workspaceScaleOverride = nil
        watchingAgent = false

        let kind = hello.resolvedDeviceKind()
        session.viewerKind = kind
        // Desktop viewers mirror a physical screen; TV, iPad, and iPhone get a dedicated virtual display.
        session.workspace = (kind != "desktop")
        activeWorkspaceMode = session.workspace

        session.audioNegotiated = hello.audioCodecs?.contains("opus") ?? false
        session.audioEnabled = session.audioNegotiated

        hostLog("[Host] viewer \(hello.deviceName) is a \(kind) -> mode=\(session.workspace ? "workspace" : "mirror"), audio=\(session.audioNegotiated ? "opus" : "off")")

        DispatchQueue.main.async {
            self.state.viewerName = hello.deviceName
            self.state.viewerMode = session.workspace ? "workspace" : "mirror"
            self.sendFrontApp()
        }
        configureStream(for: session, pixelWidth: hello.screenPixelWidth, pixelHeight: hello.screenPixelHeight,
                        sendAgentState: true)
    }

    /// The device rotated or the person picked another text size: reshape the display and restart the stream.
    func viewerResized(_ session: HostSession, size: ScreenSize) {
        guard session === viewer else { return }
        if let d = size.density { viewerDensity = d }
        viewerPixelSize = (size.pixelWidth, size.pixelHeight)
        // While the viewer watches the agent's display, its own size only matters once it comes back.
        if watchingAgent { return }
        hostLog("[Host] viewer resized to \(size.pixelWidth)x\(size.pixelHeight), density \(viewerDensity)")
        configureStream(for: session, pixelWidth: size.pixelWidth, pixelHeight: size.pixelHeight, sendAgentState: false)
    }

    func viewerSetAudioEnabled(_ session: HostSession, enabled: Bool) {
        guard session === viewer, session.audioNegotiated, session.audioEnabled != enabled else { return }
        session.audioEnabled = enabled
        hostLog("[Host] viewer \(session.deviceName) set audio=\(enabled)")
        Task {
            await self.streamer.setAudioEnabled(enabled)
        }
    }

    func viewerSetDisplayScale(_ session: HostSession, scale: Double) {
        guard session === viewer, session.workspace, !watchingAgent,
              let applied = DisplayPolicy.clampDisplayScale(scale) else { return }
        workspaceScaleOverride = applied
        appliedWorkspaceScale = applied

        let streamW = min(max(viewerPixelSize.width > 0 ? viewerPixelSize.width : 1920, 64), 4096) & ~1
        let streamH = min(max(viewerPixelSize.height > 0 ? viewerPixelSize.height : 1080, 64), 4096) & ~1
        let pts = DisplayPolicy.workspacePointSize(streamWidth: streamW, streamHeight: streamH, scale: applied)
        let fps = viewerFPS

        DispatchQueue.main.async {
            guard self.viewer === session else { return }
            self.display.configure(pointWidth: pts.width, pointHeight: pts.height, hiDPI: applied > 1.01,
                                   refreshRate: Double(fps))
            self.fitter.resetSettled()
            Task {
                for _ in 0..<8 {
                    let b = self.display.bounds
                    if abs(b.width - Double(pts.width)) <= 4 && abs(b.height - Double(pts.height)) <= 4 {
                        break
                    }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
                await self.streamer.refreshAfterDisplayModeChange()
                if self.viewer === session {
                    hostLog("[Host] workspace scale -> \(applied) (\(pts.width)x\(pts.height) pt)")
                    session.framed.send(.displayScale, json: DisplayScale(scale: applied))
                }
            }
        }
    }

    func configureStream(for session: HostSession, pixelWidth: Int, pixelHeight: Int, sendAgentState: Bool) {
        let fps = viewerFPS
        let codec: VideoCodec = .h264
        let captureAudio = session.audioNegotiated && session.audioEnabled

        DispatchQueue.main.async {
            guard self.viewer === session else { return }

            let targetDisplayID: CGDirectDisplayID
            let streamW: Int
            let streamH: Int
            let config: SessionConfig

            // La iPad siempre tiene pantalla propia con su forma (3:2/4:3): el espejo de la tele (16:9)
            // le dejaba franjas negras. La tele y el iPhone siguen viendo la pantalla real si está activado.
            let realScreen = self.mirrorRealScreenEnabled && session.viewerKind != "tablet"
                ? DisplayPolicy.mirrorDisplayID(excluding: self.excludedVirtualIDs()) : nil
            if session.workspace && realScreen == nil {
                if !self.display.isActive {
                    self.display.create(pixelWidth: 2560, pixelHeight: 1600, refreshRate: 60)
                }
                self.mirrorDisplayID = nil
                self.activeWorkspaceMode = true

                streamW = min(max(pixelWidth > 0 ? pixelWidth : 1920, 64), 4096) & ~1
                streamH = min(max(pixelHeight > 0 ? pixelHeight : 1080, 64), 4096) & ~1
                let scale = DisplayPolicy.effectiveWorkspaceScale(
                    viewerKind: session.viewerKind,
                    viewerDensity: self.viewerDensity,
                    scaleOverride: self.workspaceScaleOverride
                )
                self.appliedWorkspaceScale = scale
                let pts = DisplayPolicy.workspacePointSize(streamWidth: streamW, streamHeight: streamH, scale: scale)
                self.display.configure(pointWidth: pts.width, pointHeight: pts.height, hiDPI: scale > 1.01,
                                       refreshRate: Double(fps))
                self.fitter.resetSettled()
                targetDisplayID = self.display.displayID

                config = SessionConfig(
                    pixelWidth: streamW,
                    pixelHeight: streamH,
                    fps: fps,
                    codec: codec,
                    audioCodec: session.audioNegotiated ? "opus" : nil,
                    audioSampleRate: session.audioNegotiated ? AudioFormat.sampleRate : nil,
                    audioChannels: session.audioNegotiated ? AudioFormat.channels : nil,
                    audioFrameMs: session.audioNegotiated ? AudioFormat.frameMs : nil,
                    workspace: true,
                    displayScale: scale,
                    micInput: MicSink.available
                )
            } else {
                self.activeWorkspaceMode = false
                let physicalID = DisplayPolicy.mirrorDisplayID(excluding: self.excludedVirtualIDs())
                targetDisplayID = physicalID ?? self.display.displayID
                self.mirrorDisplayID = targetDisplayID

                let src = DisplayPolicy.displayPixelSize(for: targetDisplayID)
                let maxW = pixelWidth > 0 ? pixelWidth : src.width
                let maxH = pixelHeight > 0 ? pixelHeight : src.height
                let fitted = DisplayPolicy.fitSize(srcW: src.width, srcH: src.height, maxW: maxW, maxH: maxH)
                streamW = fitted.width
                streamH = fitted.height

                config = SessionConfig(
                    pixelWidth: streamW,
                    pixelHeight: streamH,
                    fps: fps,
                    codec: codec,
                    audioCodec: session.audioNegotiated ? "opus" : nil,
                    audioSampleRate: session.audioNegotiated ? AudioFormat.sampleRate : nil,
                    audioChannels: session.audioNegotiated ? AudioFormat.channels : nil,
                    audioFrameMs: session.audioNegotiated ? AudioFormat.frameMs : nil,
                    workspace: nil,
                    displayScale: nil,
                    micInput: MicSink.available
                )
            }

            session.framed.send(.sessionConfig, json: config)
            if sendAgentState { session.framed.send(.agentState, json: self.decorated(self.arbiter.state)) }
            Task {
                do {
                    try await self.streamer.start(displayID: targetDisplayID, width: streamW,
                                                  height: streamH, fps: fps, codec: codec,
                                                  captureAudio: captureAudio)
                } catch {
                    hostLog("[Host] capture failed: \(error)")
                }
            }
        }
    }

    func setAutoFit(_ on: Bool) {
        fitter.enabled = on
        state.autoFit = on
    }

    func setMirrorRealScreen(_ on: Bool) {
        mirrorRealScreenEnabled = on
        UserDefaults.standard.set(on, forKey: "mirrorRealScreen")
        state.mirrorRealScreen = on
        if let v = viewer, !watchingAgent {
            configureStream(for: v, pixelWidth: viewerPixelSize.width, pixelHeight: viewerPixelSize.height, sendAgentState: false)
        }
    }

    func setTrustTailnet(_ on: Bool) {
        trustTailnetEnabled = on
        UserDefaults.standard.set(on, forKey: "trustTailnet")
        state.trustTailnet = on
    }

    func viewerDisconnected() {
        let wasWorkspace = activeWorkspaceMode
        viewerLock.withLock { _viewer = nil }
        viewerName = nil
        watchingAgent = false
        workspaceScaleOverride = nil
        mirrorDisplayID = nil
        injector.releaseAll()
        Task { await streamer.stop() }
        DispatchQueue.main.async {
            self.state.viewerName = nil
            self.state.viewerMode = nil
        }
        guard wasWorkspace else { return }
        // Nobody is looking at the workspace display any more: give the windows back to the Mac's screen.
        // Waits a little, so switching apps on the phone for a moment doesn't shuffle everything.
        returnWindowsWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.viewer == nil else { return }
            // An agent working on the shared display still needs its windows there.
            if self.arbiter.mode != .none && self.agentDisplay == nil { return }
            self.fitter.returnWindowsToMainDisplay()
        }
        returnWindowsWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: work)
    }

    /// The person acting on the display the agent uses pauses the agent. With a display of its own,
    /// the agent keeps going while the person works on theirs.
    func viewerInput(_ event: InputEvent) {
        let sharesDisplay = watchingAgent || agentDisplay == nil
        switch event {
        case .pointerMove: break
        default: if sharesDisplay { arbiter.pause() }
        }
        injector.handle(event)
        if case .tap(let x, let y, let button, _) = event, button == .left, !watchingAgent {
            let p = injector.point(nx: x, ny: y)
            // Give the app a moment to move focus, then tell the viewer whether to bring up the keyboard.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self else { return }
                self.viewer?.framed.send(.textFocus, json: FocusProbe.check(tap: p, bounds: self.activeDisplayBounds()))
            }
        }
    }

    /// Gestures sent from the viewer (`SYSTEM_ACTION = 25`), executed on the focused app/window.
    func viewerSystemAction(_ session: HostSession, action: String) {
        guard session === viewer else { return }
        if watchingAgent || agentDisplay == nil { arbiter.pause() }
        DispatchQueue.main.async {
            switch action {
            case "closeWindow":
                if AXIsProcessTrusted(),
                   let app = NSWorkspace.shared.frontmostApplication,
                   app.processIdentifier != getpid() {
                    let axApp = AXUIElementCreateApplication(app.processIdentifier)
                    let win = AX.attribute(axApp, kAXFocusedWindowAttribute)
                        ?? AX.attribute(axApp, kAXMainWindowAttribute)
                    if let win,
                       let closeButton = AX.attribute(win as! AXUIElement, kAXCloseButtonAttribute),
                       AXUIElementPerformAction(closeButton as! AXUIElement, kAXPressAction as CFString) == .success {
                        hostLog("[Host] gesture closeWindow via AX")
                        return
                    }
                }
                hostLog("[Host] gesture closeWindow via Cmd+W")
                self.injector.tap(13, flags: .maskCommand)
            case "nextWorkspace":
                hostLog("[Host] gesture nextWorkspace (Ctrl+Right)")
                self.injector.tap(124, flags: .maskControl)
            case "prevWorkspace":
                hostLog("[Host] gesture prevWorkspace (Ctrl+Left)")
                self.injector.tap(123, flags: .maskControl)
            case "fullscreen":
                hostLog("[Host] gesture fullscreen (Ctrl+Cmd+F)")
                self.injector.tap(3, flags: [.maskControl, .maskCommand])
            case "launcher":
                hostLog("[Host] gesture launcher (Cmd+Space)")
                self.injector.tap(49, flags: .maskCommand)
            case "minimize":
                hostLog("[Host] gesture minimize (Cmd+M)")
                self.injector.tap(46, flags: .maskCommand)
            default:
                hostLog("[Host] ignoring unknown systemAction: \(action)")
            }
        }
    }

    private func sendFrontApp() {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return }
        viewer?.framed.send(.frontApp, json: FrontApp(bundleID: app.bundleIdentifier ?? "",
                                                      name: app.localizedName ?? "App"))
    }

    // MARK: Menu actions

    func setOpenAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            DispatchQueue.main.async { self.state.openAtLoginError = nil }
        } catch {
            hostLog("[Host] login item: \(error)")
            DispatchQueue.main.async { self.state.openAtLoginError = error.localizedDescription }
        }
        refreshState()
    }
}
