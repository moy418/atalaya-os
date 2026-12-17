import SwiftUI
import UIKit
import Network
import CryptoKit
import AVFoundation
import CoreMedia
import AtalayaKit

// MARK: - Conexión (protocolo v1 de Atalaya OS, como el visor de iPhone/iPad, con deviceKind "tv")

final class TVConnection {
    enum Event { case needsCode(String), config(SessionConfig, String), failed(String), closed }
    var onEvent: ((Event) -> Void)?
    var onVideo: ((VideoPacket) -> Void)?
    var onAudio: ((AudioPacket) -> Void)?

    private let framed: FramedConnection
    private let queue = DispatchQueue(label: "atalaya.tv.net", qos: .userInteractive)
    private let identity = Identity.loadOrCreate(account: "viewer-identity")
    private let ephemeral = Curve25519.KeyAgreement.PrivateKey()
    private let hello: Hello
    private var ack: HelloAck?
    private var transcript = Data()
    private var authenticated = false
    private var failedReason: String?

    init(endpoint: NWEndpoint, pixelWidth: Int, pixelHeight: Int) {
        framed = FramedConnection(connection: NWConnection(to: endpoint, using: FramedConnection.tcpParameters()), queue: queue)
        let eph = ephemeral.publicKey.rawRepresentation
        // The public app ships no shared key: new computers are paired with their 6-digit code.
        let proof: Data? = nil
        hello = Hello(deviceName: "Apple TV", ephemeralKey: eph, identityKey: identity.publicKey,
                      screenPixelWidth: pixelWidth, screenPixelHeight: pixelHeight, maxFPS: 60, codecs: [.h264, .hevc],
                      density: 2.0, deviceKind: "tv", audioCodecs: ["opus"], householdProof: proof)
    }

    func start() {
        framed.onReady = { [weak self] in guard let self else { return }; self.framed.send(.hello, json: self.hello) }
        framed.onFrame = { [weak self] t, p in self?.handle(t, p) }
        framed.onClose = { [weak self] error in
            guard let self else { return }
            let reason = self.failedReason ?? (self.authenticated ? nil : error.map { $0.localizedDescription } ?? "No contestó")
            self.emit(reason.map { .failed($0) } ?? .closed)
        }
        framed.start()
    }
    func close() { framed.close() }
    func send(_ e: InputEvent) { framed.send(.input, json: e) }
    func requestKeyframe() { framed.send(.requestKeyframe) }
    func submitCode(_ code: String) { queue.async { try? self.finishAuth(code: code) } }

    private func emit(_ e: Event) { DispatchQueue.main.async { self.onEvent?(e) } }

    private func handle(_ type: MessageType, _ payload: Data) {
        do {
            switch type {
            case .helloAck: try handleAck(try Wire.decode(HelloAck.self, payload))
            case .authFailed:
                failedReason = (try? Wire.decode(AuthFailed.self, payload).reason) ?? "La computadora rechazó la conexión."
                framed.close()
            case .sessionConfig:
                let c = try Wire.decode(SessionConfig.self, payload)
                if let ack { UserDefaults.standard.set(ack.identityKey, forKey: "hostKey.\(ack.hostID)") }
                authenticated = true
                emit(.config(c, ack?.hostName ?? "Computadora"))
            case .video: onVideo?(try VideoPacket(decoding: payload))
            case .audio: onAudio?(try AudioPacket(decoding: payload))
            default: break
            }
        } catch { NSLog("[TV] mensaje malo \(type): \(error)") }
    }

    private func handleAck(_ a: HelloAck) throws {
        transcript = Handshake.transcript(clientEphemeral: hello.ephemeralKey, serverEphemeral: a.ephemeralKey,
                                          clientIdentity: hello.identityKey, serverIdentity: a.identityKey)
        guard Identity.verify(signature: a.signature, data: transcript, publicKey: a.identityKey) else {
            failedReason = "No se pudo verificar la identidad de la computadora."; framed.close(); return
        }
        if let pinned = UserDefaults.standard.data(forKey: "hostKey.\(a.hostID)"), pinned != a.identityKey {
            failedReason = "La identidad de esta computadora cambió."; framed.close(); return
        }
        ack = a
        if a.needsCode { emit(.needsCode(a.hostName)) } else { try finishAuth(code: nil) }
    }

    private func finishAuth(code: String?) throws {
        guard let ack else { return }
        framed.channel = try Handshake.channel(ephemeral: ephemeral, peerEphemeral: ack.ephemeralKey, transcript: transcript,
                                               code: code, isServer: false)
        framed.send(.auth, json: Auth(signature: identity.sign(transcript)))
    }
}

// MARK: - Pantalla remota: video + control remoto

/// El control de la Apple TV como trackpad: deslizar mueve el puntero, click = clic, Play/Pausa = clic derecho,
/// las orillas del control (▲▼◀︎▶︎ con click) = flechas del teclado.
final class RemoteTVView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    private var display: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
    private let videoQueue = DispatchQueue(label: "atalaya.tv.video", qos: .userInteractive)
    private var format: CMVideoFormatDescription?
    private var codec: VideoCodec = .h264
    private var waitingKey = true
    private var videoSize = CGSize(width: 16, height: 9)
    private let cursorView = UIView(frame: CGRect(x: 0, y: 0, width: 26, height: 26))
    private var cursor = CGPoint(x: 0.5, y: 0.5)
    var onInput: ((InputEvent) -> Void)?
    var onNeedKeyframe: (() -> Void)?
    var onKeyboard: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        display.videoGravity = .resizeAspect
        cursorView.backgroundColor = UIColor.white.withAlphaComponent(0.9)
        cursorView.layer.cornerRadius = 13
        cursorView.layer.borderColor = UIColor.black.cgColor
        cursorView.layer.borderWidth = 2
        addSubview(cursorView)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        addGestureRecognizer(pan)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.minimumPressDuration = 0.8
        hold.allowedPressTypes = [NSNumber(value: UIPress.PressType.select.rawValue)]
        addGestureRecognizer(hold)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFocused: Bool { true }

    func configure(_ c: SessionConfig) {
        videoQueue.async { self.codec = c.codec; self.format = nil; self.waitingKey = true; self.display.flush() }
        videoSize = CGSize(width: c.pixelWidth, height: c.pixelHeight)
        placeCursor()
    }

    func enqueue(_ p: VideoPacket) { videoQueue.async { self.decode(p) } }

    private func decode(_ p: VideoPacket) {
        if p.isKeyframe, !p.parameterSets.isEmpty { format = makeFormat(p.parameterSets); waitingKey = false }
        guard !waitingKey, let format else { DispatchQueue.main.async { self.onNeedKeyframe?() }; return }
        if display.status == .failed { display.flush(); waitingKey = true; DispatchQueue.main.async { self.onNeedKeyframe?() }; return }
        let n = p.sampleData.count
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: n, blockAllocator: kCFAllocatorDefault,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: n, flags: 0, blockBufferOut: &block) == noErr,
              let block else { return }
        _ = p.sampleData.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: n) }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: CMTimeValue(p.ptsMicros), timescale: 1_000_000), decodeTimeStamp: .invalid)
        var sizes = [n]
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: 1,
                                        sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &sizes,
                                        sampleBufferOut: &sample) == noErr, let sample else { return }
        if let att = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(att) > 0 {
            let d = unsafeBitCast(CFArrayGetValueAtIndex(att, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(d, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        display.enqueue(sample)
    }

    private func makeFormat(_ sets: [Data]) -> CMVideoFormatDescription? {
        let datas = sets.map { $0 as NSData }
        let ptrs = datas.map { $0.bytes.assumingMemoryBound(to: UInt8.self) }
        let sizes = datas.map { $0.length }
        var f: CMVideoFormatDescription?
        _ = withExtendedLifetime(datas) {
            codec == .hevc
                ? CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: kCFAllocatorDefault, parameterSetCount: ptrs.count, parameterSetPointers: ptrs,
                                                                      parameterSetSizes: sizes, nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &f)
                : CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: kCFAllocatorDefault, parameterSetCount: ptrs.count, parameterSetPointers: ptrs,
                                                                      parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &f)
        }
        return f
    }

    private var videoRect: CGRect { AVMakeRect(aspectRatio: videoSize, insideRect: bounds) }
    override func layoutSubviews() { super.layoutSubviews(); placeCursor() }
    private func placeCursor() {
        let r = videoRect
        cursorView.center = CGPoint(x: r.minX + cursor.x * r.width, y: r.minY + cursor.y * r.height)
    }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        let r = videoRect
        guard r.width > 0 else { return }
        // Un poco de aceleración: lento es preciso, rápido cruza la pantalla.
        let speed = 1.2 + min(hypot(t.x, t.y) / 10, 2.5)
        cursor.x = min(max(cursor.x + t.x * speed / r.width, 0), 1)
        cursor.y = min(max(cursor.y + t.y * speed / r.height, 0), 1)
        placeCursor()
        onInput?(.pointerMove(x: cursor.x, y: cursor.y))
    }

    @objc private func held(_ g: UILongPressGestureRecognizer) {
        if g.state == .began { holdFired = true; onKeyboard?() }
    }
    private var holdFired = false

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for p in presses {
            switch p.type {
            case .select:
                if holdFired { holdFired = false } else { onInput?(.tap(x: cursor.x, y: cursor.y, button: .left, clickCount: 1)) }
                handled = true
            case .playPause:
                onInput?(.tap(x: cursor.x, y: cursor.y, button: .right, clickCount: 1)); handled = true
            case .upArrow: key(126); handled = true
            case .downArrow: key(125); handled = true
            case .leftArrow: key(123); handled = true
            case .rightArrow: key(124); handled = true
            default: break
            }
        }
        if !handled { super.pressesEnded(presses, with: event) }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        // Select/flechas/Play se atienden al soltar; Menu sigue su camino (salir).
        if presses.contains(where: { [.select, .playPause, .upArrow, .downArrow, .leftArrow, .rightArrow].contains($0.type) }) { return }
        super.pressesBegan(presses, with: event)
    }

    func key(_ code: UInt16) {
        onInput?(.key(code: code, down: true, modifiers: []))
        onInput?(.key(code: code, down: false, modifiers: []))
    }
}

struct RemoteTVRepresentable: UIViewRepresentable {
    let view: RemoteTVView
    func makeUIView(context: Context) -> RemoteTVView { view }
    func updateUIView(_ v: RemoteTVView, context: Context) {}
}

// MARK: - Sesión

@MainActor
final class EquipoSession: ObservableObject {
    enum Phase: Equatable { case connecting, code(String), streaming(String), failed(String) }
    @Published var phase: Phase = .connecting
    @Published var keyboardOpen = false
    let view = RemoteTVView()
    private var conn: TVConnection?
    private let audio = AudioPlayer()
    private var lastKeyframe = Date.distantPast

    func connect(endpoint: NWEndpoint) {
        let px = UIScreen.main.nativeBounds.size
        let c = TVConnection(endpoint: endpoint, pixelWidth: Int(max(px.width, px.height)), pixelHeight: Int(min(px.width, px.height)))
        c.onEvent = { [weak self] e in self?.handle(e) }
        c.onVideo = { [weak v = view] p in v?.enqueue(p) }
        c.onAudio = { [weak a = audio] p in a?.enqueue(p) }
        view.onInput = { [weak c] e in c?.send(e) }
        view.onNeedKeyframe = { [weak self] in self?.keyframe() }
        view.onKeyboard = { [weak self] in self?.keyboardOpen = true }
        conn = c
        c.start()
    }

    private func handle(_ e: TVConnection.Event) {
        print("[Equipos] \(e)")
        switch e {
        case .needsCode(let name): phase = .code(name)
        case .config(let c, let name):
            view.configure(c)
            if c.audioCodec == "opus" { audio.start() }
            phase = .streaming(name)
            keyframe()
        case .failed(let r): phase = .failed(r); audio.stop()
        case .closed: phase = .failed("Se cerró la conexión"); audio.stop()
        }
    }

    private func keyframe() {
        guard Date().timeIntervalSince(lastKeyframe) > 0.5 else { return }
        lastKeyframe = Date()
        conn?.requestKeyframe()
    }

    func submit(code: String) { phase = .connecting; conn?.submitCode(code) }
    func type(_ text: String) {
        if !text.isEmpty { conn?.send(.text(text)) }
        view.key(36)   // Return
    }
    func close() { conn?.close(); conn = nil; audio.stop() }
}

/// A computer the TV can open: found with Bonjour or added by address.
struct Equipo: Identifiable, Hashable {
    let id: String
    let name: String
    let endpoint: NWEndpoint
    let manual: Bool
    var icon: String {
        let n = name.lowercased()
        return n.contains("(linux)") ? "terminal" : n.contains("(windows)") ? "pc" : "laptopcomputer"
    }
}

/// Bonjour (`_atalaya._tcp`) plus addresses typed with the remote (Tailscale name, host name or IP).
@MainActor final class EquipoBrowser: ObservableObject {
    @Published private(set) var found: [Equipo] = []
    @Published private(set) var manual: [Equipo] = []
    private var browser: NWBrowser?
    private let key = "manualHosts"

    init() { manual = (UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(Self.manualEquipo) }

    func start() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjour(type: atalayaServiceType, domain: nil), using: FramedConnection.tcpParameters())
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let list = results.compactMap { r -> Equipo? in
                guard case let .service(name, _, _, _) = r.endpoint else { return nil }
                return Equipo(id: "bonjour:" + name, name: name, endpoint: r.endpoint, manual: false)
            }.sorted { $0.name < $1.name }
            Task { @MainActor in self?.found = list }
        }
        b.start(queue: .main)
        browser = b
    }

    func add(_ address: String) {
        let a = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let e = Self.manualEquipo(a), !manual.contains(where: { $0.name == a }) else { return }
        manual.append(e)
        UserDefaults.standard.set(manual.map(\.name), forKey: key)
    }

    func remove(_ e: Equipo) {
        manual.removeAll { $0.id == e.id }
        UserDefaults.standard.set(manual.map(\.name), forKey: key)
    }

    static func manualEquipo(_ address: String) -> Equipo? {
        guard !address.isEmpty else { return nil }
        var host = address, port = atalayaDefaultPort
        if let colon = address.lastIndex(of: ":"), address.filter({ $0 == ":" }).count == 1,
           let p = UInt16(address[address.index(after: colon)...]) {
            host = String(address[..<colon]); port = p
        }
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        return Equipo(id: "manual:" + address, name: address, endpoint: .hostPort(host: NWEndpoint.Host(host), port: nwPort), manual: true)
    }
}

// MARK: - Pantallas

struct EquiposView: View {
    @StateObject private var browser = EquipoBrowser()
    @State private var open: Equipo?
    @State private var adding = false
    @State private var address = ""
    @State private var demo = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                HStack(spacing: 16) {
                    Text("Atalaya OS").font(.title2.weight(.semibold))
                    Text("BETA").font(.caption.weight(.bold)).padding(.horizontal, 10).padding(.vertical, 4)
                        .background(.orange.opacity(0.3), in: Capsule())
                }
                if browser.found.isEmpty && browser.manual.isEmpty {
                    Text("Looking for computers on this network… Install and open the Atalaya host on your Mac, Linux or Windows computer, or add one by address.")
                        .font(.callout).foregroundStyle(.secondary).frame(maxWidth: 1200, alignment: .leading)
                }
                ScrollView(.horizontal) {
                    HStack(spacing: 50) {
                        ForEach(browser.found + browser.manual) { e in
                            Button { open = e } label: {
                                VStack(spacing: 18) {
                                    Image(systemName: e.icon).font(.system(size: 70))
                                    Text(e.name).font(.title3.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
                                    Text(e.manual ? "Added by address" : "On this network").font(.callout).foregroundStyle(.secondary)
                                }
                                .frame(width: 380, height: 280)
                            }
                            .buttonStyle(.card)
                            .contextMenu {
                                if e.manual { Button("Remove", role: .destructive) { browser.remove(e) } }
                            }
                        }
                        Button { adding = true } label: {
                            VStack(spacing: 18) {
                                Image(systemName: "plus.circle").font(.system(size: 70))
                                Text("Add by address").font(.title3.weight(.semibold))
                                Text("Tailscale name or IP").font(.callout).foregroundStyle(.secondary)
                            }
                            .frame(width: 380, height: 280)
                        }
                        .buttonStyle(.card)
                        Button { demo = true } label: {
                            VStack(spacing: 18) {
                                Image(systemName: "sparkles.tv").font(.system(size: 70))
                                Text("Demo").font(.title3.weight(.semibold))
                                Text("No computer needed").font(.callout).foregroundStyle(.secondary)
                            }
                            .frame(width: 380, height: 280)
                        }
                        .buttonStyle(.card)
                    }
                    .padding(40)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("With the remote: swipe to move the pointer · click = click · Play/Pause = right click")
                    Text("Click the edges = arrow keys · hold click = keyboard · Menu = leave")
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            .padding(80)
        }
        .onAppear {
            browser.start()
            if ProcessInfo.processInfo.arguments.contains("-AtalayaDemo") { demo = true }
        }
        .fullScreenCover(item: $open) { e in EquipoScreen(equipo: e) }
        .fullScreenCover(isPresented: $demo) { TVDemoScreen() }
        .sheet(isPresented: $adding) {
            VStack(spacing: 30) {
                Text("Add a computer").font(.title3)
                TextField("Tailscale name, host name or IP (port 47700)", text: $address).frame(width: 900)
                    .onSubmit { browser.add(address); address = ""; adding = false }
                Button("Add") { browser.add(address); address = ""; adding = false }.disabled(address.isEmpty)
            }
            .padding(60)
        }
    }
}

/// Demo mode for the TV (and App Review): a sample screen, no network.
struct TVDemoScreen: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.16, green: 0.24, blue: 0.45), Color(red: 0.45, green: 0.32, blue: 0.55)],
                           startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 24) {
                Text("Demo computer").font(.title.weight(.bold))
                Text("With a real computer, its screen shows here live, encrypted end to end. Move the pointer by swiping on the remote, click to click, and hold click for the keyboard.")
                Text("AI agents (on the Mac host) only work after you allow them, and you can pause them at any time.")
                    .foregroundStyle(.secondary)
                Button("Close") { dismiss() }
            }
            .frame(maxWidth: 1200)
            .padding(80)
        }
        .onExitCommand { dismiss() }
    }
}

struct EquipoScreen: View {
    let equipo: Equipo
    @StateObject private var session = EquipoSession()
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var text = ""

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            RemoteTVRepresentable(view: session.view).ignoresSafeArea()
            switch session.phase {
            case .connecting:
                VStack(spacing: 20) { ProgressView(); Text("Conectando con \(equipo.name)…") }.foregroundStyle(.white)
            case .code(let name):
                VStack(spacing: 24) {
                    Text("Escribe el código que muestra \(name)").font(.title3)
                    TextField("Código de 6 dígitos", text: $code).keyboardType(.numberPad).frame(width: 500)
                    Button("Conectar") { session.submit(code: code) }.disabled(code.count != 6)
                }
                .padding(50).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30))
            case .failed(let r):
                VStack(spacing: 24) {
                    Text("No se pudo conectar con \(equipo.name)").font(.title3)
                    Text(r).foregroundStyle(.secondary)
                    Button("Volver") { dismiss() }
                }
                .padding(50).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30))
            case .streaming:
                EmptyView()
            }
        }
        .onExitCommand { session.close(); dismiss() }
        .onAppear { session.connect(endpoint: equipo.endpoint) }
        .onDisappear { session.close() }
        .sheet(isPresented: $session.keyboardOpen) {
            VStack(spacing: 30) {
                Text("Escribir en \(equipo.name)").font(.title3)
                TextField("Texto (se manda con Enter)", text: $text).frame(width: 900)
                    .onSubmit { session.type(text); text = ""; session.keyboardOpen = false }
                HStack(spacing: 30) {
                    Button("Mandar") { session.type(text); text = ""; session.keyboardOpen = false }
                    Button("Solo Enter") { session.type(""); session.keyboardOpen = false }
                }
            }
            .padding(60)
        }
    }
}
