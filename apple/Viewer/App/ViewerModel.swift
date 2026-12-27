import SwiftUI
import Speech
import AVFoundation
import Network
import AtalayaKit

final class ViewerModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case connecting(String)
        case needsCode(String)
        case streaming(String)
        case failed(String)
    }

    @Published var phase: Phase = .idle
    @Published var agent = AgentState()
    @Published var agentRequest: AgentRequest?
    @Published var keyboardVisible = false
    @Published var stickyModifiers: KeyModifiers = []
    @Published var showHome = false
    @Published var apps: [RemoteApp] = []
    @Published var installedApps: [InstalledApp] = []
    let dictation = Dictation()
    @Published var showMenus = false
    @Published var showAgent = false
    @Published var frontApp: FrontApp?
    /// La computadora está en su pantalla de bloqueo (LOCK_STATE=39): se avisa encima del video.
    @Published var hostLocked = false
    /// Computadora pedida por enlace ("linux", "windows", "mac" o su nombre); la lista la abre en cuanto aparece.
    @Published var pendingTarget: String?
    @Published var agentLines: [String] = []
    @Published var watchingAgent = false
    @Published var controlsHidden = false
    /// Sonido de la computadora (se recuerda). Solo aparece el botón si el host manda Opus.
    @Published var audioOn = UserDefaults.standard.object(forKey: "audioOn") as? Bool ?? true
    @Published var hostSendsAudio = false
    let audioPlayer = AudioPlayer()
    /// La computadora acepta el micrófono de aquí (SessionConfig.micInput) y si lo estamos mandando.
    @Published var hostTakesMic = false
    @Published var micOn = false
    /// Nivel de tu voz (0…1) mientras el micrófono está prendido, para el indicador.
    @Published var micLevel: Float = 0
    let mic = MicStreamer()
    /// Aviso chico y animado de un gesto ("Cerrar ventana", "Escritorio →").
    @Published var gestureToast: String?
    @Published var showGestures = false
    private var toastWork: DispatchWorkItem?
    @Published var showAppKeys = UserDefaults.standard.bool(forKey: "showAppKeys") {
        didSet { UserDefaults.standard.set(showAppKeys, forKey: "showAppKeys"); updateBars() }
    }
    @Published var trackpadMode = UserDefaults.standard.bool(forKey: "trackpadMode") {
        didSet { UserDefaults.standard.set(trackpadMode, forKey: "trackpadMode"); screenView.trackpadMode = trackpadMode }
    }
    /// Panel de trackpad aparte (no hace falta mouse físico). Se recuerda.
    @Published var trackpadPad = UserDefaults.standard.bool(forKey: "trackpadPad") {
        didSet { UserDefaults.standard.set(trackpadPad, forKey: "trackpadPad") }
    }
    /// Botones izquierdo y derecho bajo el trackpad.
    @Published var trackpadButtons = UserDefaults.standard.object(forKey: "trackpadButtons") as? Bool ?? true {
        didSet { UserDefaults.standard.set(trackpadButtons, forKey: "trackpadButtons") }
    }
    @Published var autoKeyboard = UserDefaults.standard.object(forKey: "autoKeyboard") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoKeyboard, forKey: "autoKeyboard") }
    }
    /// The keyboard came up by itself for a text field, so it also leaves by itself.
    private var keyboardIsAuto = false
    @Published var menuBar: RemoteMenuBar?
    /// 2 = large text (Retina), 1.5 = medium, 1 = small with more space.
    @Published var density: Double = {
        let d = UserDefaults.standard.double(forKey: "density")
        return d == 0 ? 2 : d
    }()

    let browser = HostBrowser()
    let store = MachineStore()
    let screenView = RemoteScreenView()
    /// Route being tried or used for the current connection (for the connecting screen).
    @Published var connectingRoute: Route?

    /// How to open a computer from the Library.
    enum WayIn { case screen, agent }

    private var connection: ViewerConnection?
    private var lastHost: HostEntry?
    /// Computer from the Library being opened (route choice, history), and the route that answered.
    private var lastMachine: Machine?
    private var activeRoute: Route?
    private var sessionRecorded = false
    private var openAgentWhenReady = false
    private var routeTask: Task<Void, Never>?
    private var lastKeyframeRequest = Date.distantPast

    init() {
        screenView.onInput = { [weak self] event in self?.connection?.send(event) }
        screenView.onNeedKeyframe = { [weak self] in self?.requestKeyframe() }
        screenView.onStickyModifiersChange = { [weak self] m in self?.stickyModifiers = m }
        screenView.onPixelSizeChange = { [weak self] w, h in
            guard let self, case .streaming = self.phase else { return }
            self.connection?.sendScreenSize(pixelWidth: w, pixelHeight: h, density: self.density)
        }
        screenView.onHomeGesture = { [weak self] in self?.openHome() }
        dictation.onFinish = { [weak self] text in self?.connection?.send(.text(text + " ")) }
        // 4 dedos: menú de la PC (launcher). Si los controles están ocultos, primero los vuelve a mostrar.
        screenView.onToggleControls = { [weak self] in
            guard let self else { return }
            if self.controlsHidden { self.controlsHidden = false; self.showGestureToast("Controles") }
            else { self.systemGesture("launcher", "Menú de la PC") }
        }
        screenView.onSystemGesture = { [weak self] action, label in self?.systemGesture(action, label) }
        screenView.trackpadMode = trackpadMode
        updateBars()
    }

    // MARK: Connection

    func connect(_ host: HostEntry) { connect(host, keepMachine: false) }

    private func connect(_ host: HostEntry, keepMachine: Bool) {
        if !keepMachine { lastMachine = nil; activeRoute = nil }
        connection?.close()
        lastHost = host
        phase = .connecting(host.name)

        let screen = UIScreen.main
        let size = screen.bounds.size
        let c = ViewerConnection(endpoint: host.endpoint,
                                 pixelWidth: Int(size.width * screen.scale),
                                 pixelHeight: Int(size.height * screen.scale),
                                 maxFPS: screen.maximumFramesPerSecond,
                                 density: density)
        c.onEvent = { [weak self, weak c] event in
            guard let self, let c, c === self.connection else { return }
            self.handle(event)
        }
        c.onVideo = { [weak view = self.screenView] packet in view?.enqueue(packet) }
        c.onAudio = { [weak player = self.audioPlayer] packet in player?.enqueue(packet) }
        connection = c
        c.start()
    }

    /// Abre una computadora por enlace. Si ya se está viendo esa, no hace nada; si es otra, cambia.
    func open(target raw: String) {
        let t = raw.lowercased().trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        switch phase {
        case .streaming(let n), .connecting(let n), .needsCode(let n):
            let kind = HostKind(n)
            let same: Bool = switch t {
            case "pc": kind != .mac
            case "linux": kind == .linux
            case "windows": kind == .windows
            case "mac": kind == .mac
            default: n.lowercased().hasPrefix(t)
            }
            if same { return }
            disconnect()
        case .failed:
            disconnect()
        case .idle:
            break
        }
        pendingTarget = t
    }

    // MARK: Library routes

    /// Opens a computer from the Library: tries its routes in order (Automatic: the first that answers),
    /// then connects. If none answers, it still connects with the first one so the real error shows.
    func connect(machine: Machine, way: WayIn = .screen, only route: Route? = nil) {
        let order = route.map { [$0] } ?? machine.route.order
        let candidates: [(Route, NWEndpoint)] = order.compactMap { r in endpoint(for: machine, route: r).map { (r, $0) } }
        routeTask?.cancel()
        connection?.close()
        connection = nil
        lastMachine = machine
        guard let first = candidates.first else {
            phase = .failed("\(machine.name) no tiene dirección para esa ruta. Tócala en Library y agrega su nombre de Tailscale o su dirección local.")
            return
        }
        sessionRecorded = false
        openAgentWhenReady = way == .agent
        phase = .connecting(machine.name)
        connectingRoute = first.0
        routeTask = Task { @MainActor [weak self] in
            var chosen = first
            if candidates.count > 1 {
                for c in candidates {
                    self?.connectingRoute = c.0
                    if await EndpointProbe.answers(c.1) { chosen = c; break }
                    if Task.isCancelled { return }
                }
            }
            guard let self, !Task.isCancelled, case .connecting = self.phase else { return }
            self.connectingRoute = chosen.0
            self.activeRoute = chosen.0
            self.connect(HostEntry(name: machine.name, endpoint: chosen.1, isManual: machine.bonjourName == nil), keepMachine: true)
        }
    }

    /// Where a route of a computer points: its saved address, or for Local, the Bonjour service if it's on this network.
    func endpoint(for m: Machine, route: Route) -> NWEndpoint? {
        if let a = m.address(for: route), let e = AddressParser.endpoint(a) { return e }
        if route == .local, let b = m.bonjourName, let h = browser.discovered.first(where: { $0.name == b }) { return h.endpoint }
        return nil
    }

    /// Whether a computer can be reached by this route right now (an address is saved, or Bonjour sees it).
    func hasRoute(_ m: Machine, _ route: Route) -> Bool { endpoint(for: m, route: route) != nil }

    func reconnect() {
        if let lastMachine {
            connect(machine: store.machine(id: lastMachine.id) ?? lastMachine)
        } else if let lastHost {
            connect(lastHost)
        }
    }

    func disconnect() {
        routeTask?.cancel()
        routeTask = nil
        connectingRoute = nil
        openAgentWhenReady = false
        connection?.close()
        connection = nil
        phase = .idle
        agent = AgentState()
        agentRequest = nil
        installedApps = []
        if dictation.active { dictation.cancel() }
        agentLines = []
        watchingAgent = false
        frontApp = nil
        keyboardVisible = false
        screenView.resetZoom()
        audioPlayer.stop()
        hostSendsAudio = false
        mic.stop(); micOn = false; hostTakesMic = false
        screenView.resignFirstResponder()
    }

    func submitCode(_ code: String) {
        guard case .needsCode(let name) = phase else { return }
        phase = .connecting(name)
        connection?.submitCode(code)
    }

    private func handle(_ event: ViewerConnection.Event) {
        switch event {
        case .needsCode(let hostName):
            phase = .needsCode(hostName)
        case .config(let config, let hostName):
            watchingAgent = config.agentDisplay ?? false
            screenView.keepVisible(nil)
            screenView.configure(config)
            hostTakesMic = config.micInput == true
            if !hostTakesMic && micOn { mic.stop(); micOn = false }
            hostSendsAudio = config.audioCodec == "opus"
            if hostSendsAudio {
                if audioOn { audioPlayer.start() } else { connection?.setAudio(enabled: false) }
            }
            hostLocked = false
            phase = .streaming(hostName)
            if let m = lastMachine, !sessionRecorded {
                sessionRecorded = true
                store.didConnect(m, route: activeRoute ?? .local)
            }
            if openAgentWhenReady {
                openAgentWhenReady = false
                showAgent = true
            }
            requestKeyframe()
        case .agentState(let s):
            agent = s
        case .agentRequest(let r):
            agentRequest = r
        case .clipboard(let text):
            UIPasteboard.general.string = text
        case .appList(let list):
            apps = list
        case .menuBar(let bar):
            menuBar = bar
        case .installedApps(let list):
            installedApps = list
        case .frontApp(let app):
            frontApp = app
        case .lockState(let locked):
            hostLocked = locked
        case .agentActivity(let lines):
            agentLines = lines
        case .textFocus(let focus):
            handle(focus)
        case .failed(let reason):
            connection = nil
            phase = .failed(reason)
        case .closed:
            connection = nil
            if case .streaming = phase { phase = .failed("Se perdió la conexión con la computadora.") } else { phase = .idle }
        }
    }

    private func requestKeyframe() {
        guard Date().timeIntervalSince(lastKeyframeRequest) > 0.5 else { return }
        lastKeyframeRequest = Date()
        connection?.requestKeyframe()
    }

    // MARK: Keyboard for text fields

    private func handle(_ focus: TextFocus) {
        guard autoKeyboard, !screenView.hardwareKeyboard else { return }
        if focus.focused {
            screenView.keepVisible(focus.y)
            if !keyboardVisible {
                keyboardIsAuto = true
                keyboardVisible = true
                screenView.setSoftwareKeyboard(true)
                updateBars()
            }
        } else {
            screenView.keepVisible(nil)
            if keyboardVisible && keyboardIsAuto {
                keyboardIsAuto = false
                keyboardVisible = false
                screenView.setSoftwareKeyboard(false)
                updateBars()
            }
        }
    }

    /// Tells the screen view how tall the bars above the keyboard are, so typing stays visible.
    private func updateBars() {
        // The app keys and control bar sit under the Mac (behind the keyboard); only the key bar floats above it.
        screenView.barsHeight = 60
    }

    func watchAgent(_ on: Bool) { connection?.watch(agent: on) }
    func copyAgentSetup() { connection?.copyAgentSetup() }
    func takeBackControl() { connection?.releaseControl() }

    func press(_ key: AppKey) {
        guard let code = MacKeys.byName[key.key] else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        screenView.tapKey(code, modifiers: key.modifiers)
    }

    // MARK: Agents

    /// Takes the request itself: SwiftUI clears `agentRequest` (the alert's item) before running the
    /// button's action, so reading it here would find nil and the answer would never reach the Mac.
    func decide(_ request: AgentRequest, allow: Bool) {
        connection?.decide(request, allow: allow)
        if agentRequest?.id == request.id { agentRequest = nil }
    }

    func pauseAgent() { connection?.pauseAgent() }
    func resumeAgent() { connection?.resumeAgent() }

    // MARK: Keyboard and clipboard

    func setKeyboard(_ visible: Bool) {
        keyboardVisible = visible
        keyboardIsAuto = false
        if !visible { screenView.keepVisible(nil) }
        screenView.setSoftwareKeyboard(visible)
    }

    func toggleSticky(_ m: KeyModifiers) {
        if screenView.stickyModifiers.contains(m) { screenView.stickyModifiers.remove(m) }
        else { screenView.stickyModifiers.insert(m) }
        stickyModifiers = screenView.stickyModifiers
    }

    func tapKey(_ name: String) {
        guard let code = MacKeys.byName[name] else { return }
        screenView.tapKey(code, modifiers: screenView.stickyModifiers)
        screenView.stickyModifiers = []
        stickyModifiers = []
    }

    // MARK: Home screen and text size

    func openHome() {
        apps = []
        showHome = true
        connection?.requestApps()
        if installedApps.isEmpty { connection?.requestInstalledApps() }
    }

    func open(_ app: RemoteApp) {
        connection?.focusApp(app.id)
        showHome = false
    }

    // MARK: Sonido

    func toggleAudio() {
        audioOn.toggle()
        UserDefaults.standard.set(audioOn, forKey: "audioOn")
        connection?.setAudio(enabled: audioOn)
        if audioOn { audioPlayer.start() } else { audioPlayer.stop() }
    }

    // MARK: Micrófono a la computadora

    func toggleMic() {
        if micOn {
            mic.stop(); micOn = false; micLevel = 0
            showGestureToast("Micrófono apagado")
            return
        }
        AVAudioApplication.requestRecordPermission { [weak self] ok in
            DispatchQueue.main.async {
                guard let self else { return }
                guard ok else { self.showGestureToast("Permite el micrófono en Ajustes → Atalaya OS"); return }
                if self.dictation.active { self.dictation.cancel() }
                self.mic.onPacket = { [weak conn = self.connection] p in conn?.sendMic(p) }
                self.mic.onLevel = { [weak self] l in DispatchQueue.main.async { self?.micLevel = l } }
                do {
                    try self.mic.start()
                    self.micOn = true
                    // Si a los 3 s no salió ni un paquete, decirlo en vez de quedarse callado.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                        guard let self, self.micOn, self.mic.sent == 0 else { return }
                        self.showGestureToast("El micrófono de la iPad no está grabando")
                    }
                    if self.audioOn && self.hostSendsAudio { self.audioPlayer.stop(); self.audioPlayer.start() }
                    self.showGestureToast("Tu micrófono ya es el de la computadora")
                } catch {
                    self.showGestureToast(error.localizedDescription)
                }
            }
        }
    }

    // MARK: Gestos

    func systemGesture(_ action: String, _ label: String) {
        if action == "apps" { openHome() } else { connection?.systemAction(action) }
        showGestureToast(label)
    }

    func showGestureToast(_ text: String) {
        toastWork?.cancel()
        gestureToast = text
        let work = DispatchWorkItem { [weak self] in self?.gestureToast = nil }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: work)
    }

    func openMenus() {
        menuBar = nil
        showMenus = true
        connection?.requestMenus()
    }

    func pick(_ item: RemoteMenuItem) {
        connection?.pickMenu(item.path)
        showMenus = false
    }

    func launch(_ app: InstalledApp) {
        connection?.launchApp(app.id)
        showHome = false
    }

    func setDensity(_ d: Double) {
        density = d
        UserDefaults.standard.set(d, forKey: "density")
        let size = screenView.lastReportedSize
        if size.width > 0 {
            connection?.sendScreenSize(pixelWidth: Int(size.width), pixelHeight: Int(size.height), density: d)
        }
    }

    func pasteToMac() {
        if let text = UIPasteboard.general.string { connection?.sendClipboard(text) }
    }

    func copyFromMac() { connection?.requestClipboard() }
}

/// Speech to text on the device; the finished text is typed on the Mac.
final class Dictation: ObservableObject {
    @Published var active = false
    @Published var transcript = ""
    @Published var error: String?
    var onFinish: ((String) -> Void)?

    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var delivered = true

    func toggle() {
        if active { stop() } else { start() }
    }

    func start() {
        error = nil
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    self.error = "Permite el reconocimiento de voz para Atalaya en Ajustes."
                    return
                }
                AVAudioApplication.requestRecordPermission { granted in
                    DispatchQueue.main.async {
                        if granted { self.begin() } else { self.error = "Permite el micrófono para Atalaya en Ajustes." }
                    }
                }
            }
        }
    }

    private func begin() {
        guard !active else { return }
        guard let recognizer, recognizer.isAvailable else {
            error = "El dictado no está disponible ahora."
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            // Keep the audio on the phone when the language supports it.
            if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
            request = req

            let input = engine.inputNode
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
                req.append(buffer)
            }
            engine.prepare()
            try engine.start()

            transcript = ""
            delivered = false
            active = true
            task = recognizer.recognitionTask(with: req) { [weak self] result, failure in
                DispatchQueue.main.async {
                    guard let self, !self.delivered else { return }
                    if let result {
                        self.transcript = result.bestTranscription.formattedString
                        if result.isFinal { self.finish(send: true) }
                    } else if failure != nil {
                        self.finish(send: true)
                    }
                }
            }
        } catch {
            self.error = "No se pudo usar el micrófono."
            finish(send: false)
        }
    }

    /// Stops listening and types what was heard.
    func stop() {
        guard active else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        // The final result normally arrives right away; don't wait forever for it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.finish(send: true) }
    }

    func cancel() {
        finish(send: false)
    }

    private func finish(send: Bool) {
        guard !delivered else { return }
        delivered = true
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        task?.cancel()
        task = nil
        request = nil
        active = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        transcript = ""
        if send, !text.isEmpty { onFinish?(text) }
    }
}
