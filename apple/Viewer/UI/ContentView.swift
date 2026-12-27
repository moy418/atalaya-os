import SwiftUI
import Network
import AtalayaKit

struct ContentView: View {
    @ObservedObject var model: ViewerModel
    @AppStorage(AppearanceSetting.storageKey) private var appearance = AppearanceSetting.system.rawValue

    var body: some View {
        phaseView
            .preferredColorScheme(model.phase == .idle ? AppearanceSetting(rawValue: appearance)?.scheme : ColorScheme.dark)
    }

    @ViewBuilder private var phaseView: some View {
        switch model.phase {
        case .streaming:
            SessionView(model: model)
        case .needsCode(let host):
            PairingCodeView(hostName: host, onSubmit: model.submitCode, onCancel: model.disconnect)
        case .connecting(let host):
            CenteredCard {
                ProgressView().controlSize(.large)
                Text("Conectando con \(host)…").font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                if let route = model.connectingRoute {
                    Label(route.phrase, systemImage: route.icon).font(.subheadline).opacity(0.7)
                }
                Button("Cancelar", action: model.disconnect).buttonStyle(CardButtonStyle())
            }
        case .failed(let reason):
            CenteredCard {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 40)).foregroundStyle(.orange)
                Text("No se pudo conectar").font(.title3.weight(.semibold))
                Text(reason).multilineTextAlignment(.center).foregroundStyle(OS.ink.opacity(0.7))
                HStack(spacing: 12) {
                    Button("Volver", action: model.disconnect).buttonStyle(CardButtonStyle())
                    Button("Reintentar", action: model.reconnect).buttonStyle(CardButtonStyle(prominent: true))
                }
            }
        case .idle:
            ConnectionsView(model: model, browser: model.browser, store: model.store, target: $model.pendingTarget)
        }
    }
}

// MARK: - Estilo de Atalaya (el mismo de la tele: cielo claro, tinta azul marino, tarjetas translúcidas)

enum OS {
    static let ink = Color(red: 0.10, green: 0.16, blue: 0.30)
    static let skyTop = Color(red: 0.40, green: 0.55, blue: 0.73)
    static let skyBottom = Color(red: 0.64, green: 0.75, blue: 0.87)
    static let linux = Color(red: 0x4D / 255, green: 0x73 / 255, blue: 0xD9 / 255)
    static let windows = Color(red: 0.16, green: 0.55, blue: 0.85)
    static let mac = Color(red: 0.45, green: 0.45, blue: 0.55)
    static let space = Color(red: 0.50, green: 0.30, blue: 0.80)
    static let ok = Color(red: 0.12, green: 0.60, blue: 0.35)
    static let card = Color.white.opacity(0.22)
    static let cardStroke = Color.white.opacity(0.30)
}

/// Fondo de cielo de Atalaya, con texto en tinta oscura y controles en modo claro (se lee bien).
struct SkyBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .foregroundStyle(OS.ink)
            .tint(OS.ink)
            .environment(\.colorScheme, .light)
            .background(LinearGradient(colors: [OS.skyTop, OS.skyBottom], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }
}
extension View { func skyBackground() -> some View { modifier(SkyBackground()) } }

/// Etiqueta corta en mayúsculas, como en la tele (LINUX, ESPACIO, EN LÍNEA).
struct Chip: View {
    var text: String; var color: Color; var icon: String? = nil; var dot = false
    var body: some View {
        HStack(spacing: 5) {
            if dot { Circle().fill(color).frame(width: 7, height: 7) }
            if let icon { Image(systemName: icon).font(.caption2.weight(.bold)) }
            Text(text).font(.caption.weight(.bold)).tracking(0.6).lineLimit(1)
        }
        .fixedSize()
        .foregroundStyle(color)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.white.opacity(0.45), in: Capsule())
    }
}

/// Contenido centrado en una tarjeta, con ancho máximo para que en iPad no se estire.
struct CenteredCard<Content: View>: View {
    var maxWidth: CGFloat = 520
    @ViewBuilder var content: Content
    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 18) { content }
                    .padding(28)
                    .frame(maxWidth: maxWidth)
                    .background(OS.card, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(OS.cardStroke))
                    .padding(20)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .skyBackground()
    }
}

/// Botón tipo tarjeta: claro de tocar, grande.
struct CardButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(minWidth: 120, minHeight: 50)
            .padding(.horizontal, 18)
            .foregroundStyle(prominent ? Color.white : OS.ink)
            .background(prominent ? OS.ink : Color.white.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

/// Qué sistema es, por el nombre que anuncia el host: "name (Linux)", "… (Windows)", si no, la Mac.
enum HostKind {
    case linux, windows, mac
    init(_ name: String) {
        let n = name.lowercased()
        self = n.contains("(linux)") ? .linux : n.contains("(windows)") ? .windows : .mac
    }
    var label: String { switch self { case .linux: "LINUX"; case .windows: "WINDOWS"; case .mac: "MAC" } }
    var color: Color { switch self { case .linux: OS.linux; case .windows: OS.windows; case .mac: OS.mac } }
    var icon: String { switch self { case .linux: "terminal"; case .windows: "pc"; case .mac: "laptopcomputer" } }
    /// Dónde aparece el código de emparejamiento.
    var codeHint: String {
        switch self {
        case .linux: "El código aparece en un aviso en la PC."
        case .windows: "El código aparece en el aviso de la PC."
        case .mac: "El código aparece en el menú de Atalaya en la Mac."
        }
    }
}

/// Lo que la app que lleva el visor puede ofrecer en la lista (Atalaya OS: abrir el Deck de una computadora).
/// En el visor solo (Atalaya.xcodeproj) queda en nil y no se muestra el botón.
public enum ViewerHooks {
    /// Abre el Deck en "linux", "windows" o "mac" (nil: el que esté elegido).
    @MainActor public static var openDeck: ((String?) -> Void)?
}

/// Modo espacio (pantalla virtual propia) si el nombre lo dice; si no, espejo de la pantalla real.
func isSpaceMode(_ name: String) -> Bool { name.lowercased().contains("espacio") }

// MARK: - Lista de computadoras

/// Prueba si una dirección contesta en el puerto de Atalaya (1 s de espera).
enum PortProbe {
    static func isOpen(_ host: String, _ port: UInt16) async -> Bool {
        await withCheckedContinuation { cont in
            let q = DispatchQueue(label: "atalaya.probe")
            guard let p = NWEndpoint.Port(rawValue: port) else { cont.resume(returning: false); return }
            let c = NWConnection(host: NWEndpoint.Host(host), port: p, using: .tcp)
            var done = false
            func finish(_ ok: Bool) {
                guard !done else { return }
                done = true
                c.cancel()
                cont.resume(returning: ok)
            }
            c.stateUpdateHandler = { st in
                switch st {
                case .ready: finish(true)
                case .failed, .waiting, .cancelled: finish(false)
                default: break
                }
            }
            c.start(queue: q)
            q.asyncAfter(deadline: .now() + 1.0) { finish(false) }
        }
    }
}

/// Computers found with Bonjour on this network, plus the ones added by address (Tailscale name or IP).
/// Nothing is built in: a new install starts empty and finds hosts by itself.
/// The viewer now opens `ConnectionsView` (Library/ConnectionsView.swift); this list stays for apps that embed the viewer.
struct HostListView: View {
    @ObservedObject var browser: HostBrowser
    let onSelect: (HostEntry) -> Void
    /// Computer asked for by link (`atalayaos://open?host=linux|windows|mac|<name>`): opens as soon as it shows up.
    @Binding var target: String?
    @State private var address = ""
    @State private var showDemo = false
    @State private var searchedLongEnough = false
    @Environment(\.horizontalSizeClass) private var hsc

    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: hsc == .regular ? 2 : 1) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if browser.discovered.isEmpty && browser.manual.isEmpty {
                    emptyState
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(browser.discovered) { h in
                            HomeMachineCard(name: displayName(h.name), detail: "\(HostKind(h.name).label.capitalized) · on this network",
                                            kind: HostKind(h.name), status: .online, viaTailscale: false, systems: [],
                                            deck: ViewerHooks.openDeck == nil ? nil : { ViewerHooks.openDeck?(deckProfile(h.name)) }) {
                                onSelect(h)
                            }
                        }
                        ForEach(browser.manual) { h in
                            HostCard(host: h) { onSelect(h) }
                                .contextMenu { Button("Remove", systemImage: "trash", role: .destructive) { browser.removeManual(h) } }
                        }
                    }
                }
                addByAddress
                demoRow
            }
            .padding(.horizontal, 24).padding(.vertical, 20)
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity)
        }
        .skyBackground()
        .onAppear {
            browser.start()
            // Screenshots and App Review: launch with -AtalayaDemo to open the demo directly.
            if ProcessInfo.processInfo.arguments.contains("-AtalayaDemo") { showDemo = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { searchedLongEnough = true }
        }
        .onChange(of: autoKey, initial: true) { openTarget() }
        .fullScreenCover(isPresented: $showDemo) { DemoScreen { showDemo = false } }
    }

    /// "mac-mini (Linux) · espacio" -> "mac-mini (Linux) · espacio": hosts already announce a readable name.
    private func displayName(_ n: String) -> String { n }
    private func deckProfile(_ n: String) -> String {
        switch HostKind(n) { case .linux: "linux"; case .windows: "windows"; case .mac: "mac" }
    }

    // MARK: link (atalayaos://open?host=…)

    private var autoKey: String { target.map { "\($0)|\(browser.discovered.map(\.name).joined(separator: ","))" } ?? "" }

    private func openTarget() {
        guard let t = target?.lowercased() else { return }
        let all = browser.discovered + browser.manual
        let match = all.first { h in
            let n = h.name.lowercased()
            switch t {
            case "linux": return HostKind(h.name) == .linux
            case "windows": return HostKind(h.name) == .windows
            case "mac": return HostKind(h.name) == .mac
            case "pc": return HostKind(h.name) != .mac
            default: return n == t || n.hasPrefix(t)
            }
        }
        if let match { target = nil; onSelect(match) }
        else if searchedLongEnough { target = nil }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "light.beacon.max.fill").font(.title2.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(LinearGradient(colors: [Color(red: 0.13, green: 0.20, blue: 0.40), Color(red: 0.25, green: 0.35, blue: 0.62)],
                                           startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("Atalaya OS").font(.largeTitle.weight(.bold)).lineLimit(1).minimumScaleFactor(0.8)
                    Chip(text: "BETA", color: OS.ink.opacity(0.7))
                }
                Text(summary).font(.subheadline).opacity(0.7)
            }
            Spacer(minLength: 0)
            if let open = ViewerHooks.openDeck {
                Button { open(nil) } label: {
                    Image(systemName: "square.grid.3x3.square").font(.title3.weight(.semibold))
                        .frame(width: 46, height: 46).background(.white.opacity(0.4), in: Circle())
                }
                .accessibilityLabel("Open the Deck")
            }
        }
    }

    private var summary: String {
        let n = browser.discovered.count
        if n == 0 { return searchedLongEnough ? "No computers found on this network yet" : "Looking for computers…" }
        return "\(n) found on this network · tap one to see it"
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Set up a computer", systemImage: "desktopcomputer").font(.title3.weight(.bold))
            Text("1. Install the Atalaya host on your Mac, Linux or Windows computer and open it.")
            Text("2. Keep this device on the same Wi-Fi. The computer shows up here by itself.")
            Text("3. Tap it and type the 6-digit code the computer shows.")
            Text("Away from home? Install Tailscale on both and add the computer by its Tailscale name below.")
                .font(.footnote).opacity(0.7)
        }
        .font(.subheadline)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OS.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(OS.cardStroke))
    }

    /// Add a computer by Tailscale name, host name or IP (optionally host:port).
    private var addByAddress: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("ADD BY ADDRESS", systemImage: "plus.circle").font(.caption.weight(.bold)).tracking(1).opacity(0.65)
            HStack(spacing: 10) {
                TextField("Tailscale name, host name or IP", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .onSubmit(add)
                    .padding(.horizontal, 14).frame(height: 46)
                    .background(.white.opacity(0.35), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Button("Add", action: add).buttonStyle(CardButtonStyle(prominent: true)).disabled(address.isEmpty)
                    .opacity(address.isEmpty ? 0.5 : 1)
            }
            Text("Use this for computers Bonjour can't see, like over Tailscale or another VPN. Port 47700 unless you add :port.")
                .font(.footnote).opacity(0.65)
        }
        .padding(.top, 6)
        .frame(maxWidth: 620, alignment: .leading)
    }

    /// Demo mode: a sample screen to try the controls without a computer (also for App Review).
    private var demoRow: some View {
        Button { showDemo = true } label: {
            Label("Try the demo (no computer needed)", systemImage: "sparkles.tv")
        }
        .buttonStyle(CardButtonStyle())
        .padding(.top, 4)
    }

    private func add() {
        browser.addManual(address)
        address = ""
    }
}

enum MachineStatus: Equatable {
    case online, off, checking, other(String)
    var chip: Chip {
        switch self {
        case .online: Chip(text: "EN LÍNEA", color: OS.ok, dot: true)
        case .off: Chip(text: "APAGADA", color: OS.ink.opacity(0.55), dot: true)
        case .checking: Chip(text: "BUSCANDO…", color: OS.ink.opacity(0.55))
        case .other(let t): Chip(text: t, color: Color(red: 0.75, green: 0.45, blue: 0.05), dot: true)
        }
    }
}

/// Logo del sistema en un cuadro: la manzana de Mac, la ventana de Windows y un Tux sencillo para Linux.
struct OSLogo: View {
    let kind: HostKind
    var body: some View {
        GeometryReader { g in
            let s = g.size.width
            ZStack {
                RoundedRectangle(cornerRadius: s * 0.27, style: .continuous).fill(background)
                switch kind {
                case .mac: Image(systemName: "apple.logo").font(.system(size: s * 0.5, weight: .medium)).foregroundStyle(.white).offset(y: -s * 0.02)
                case .windows: WindowsMark().fill(.white).frame(width: s * 0.5, height: s * 0.5)
                case .linux: Tux().frame(width: s * 0.62, height: s * 0.72)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
    private var background: some ShapeStyle {
        switch kind {
        case .mac: AnyShapeStyle(LinearGradient(colors: [Color(white: 0.35), Color(white: 0.15)], startPoint: .top, endPoint: .bottom))
        case .windows: AnyShapeStyle(LinearGradient(colors: [Color(red: 0.0, green: 0.55, blue: 0.95), Color(red: 0.0, green: 0.40, blue: 0.80)], startPoint: .top, endPoint: .bottom))
        case .linux: AnyShapeStyle(LinearGradient(colors: [Color(red: 0.98, green: 0.93, blue: 0.70), Color(red: 0.95, green: 0.80, blue: 0.35)], startPoint: .top, endPoint: .bottom))
        }
    }
}

/// Cuatro cuadros, como el logo de Windows.
struct WindowsMark: Shape {
    func path(in r: CGRect) -> Path {
        let gap = r.width * 0.08, w = (r.width - gap) / 2, h = (r.height - gap) / 2
        var p = Path()
        for (x, y) in [(0.0, 0.0), (1.0, 0.0), (0.0, 1.0), (1.0, 1.0)] {
            p.addRect(CGRect(x: r.minX + x * (w + gap), y: r.minY + y * (h + gap), width: w, height: h))
        }
        return p
    }
}

/// Pingüino sencillo (Tux) hecho con óvalos.
struct Tux: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let orange = Color(red: 0.98, green: 0.65, blue: 0.10)
            ZStack {
                Ellipse().fill(Color(white: 0.08)).frame(width: w * 0.86, height: h * 0.92).offset(y: h * 0.02)       // cuerpo
                Ellipse().fill(Color(white: 0.97)).frame(width: w * 0.56, height: h * 0.56).offset(y: h * 0.16)       // panza
                Group {                                                                                               // ojos
                    Ellipse().fill(.white).frame(width: w * 0.17, height: h * 0.15).offset(x: -w * 0.11, y: -h * 0.27)
                    Ellipse().fill(.white).frame(width: w * 0.17, height: h * 0.15).offset(x: w * 0.11, y: -h * 0.27)
                    Circle().fill(.black).frame(width: w * 0.07).offset(x: -w * 0.09, y: -h * 0.26)
                    Circle().fill(.black).frame(width: w * 0.07).offset(x: w * 0.09, y: -h * 0.26)
                }
                Ellipse().fill(orange).frame(width: w * 0.28, height: h * 0.11).offset(y: -h * 0.15)                  // pico
                Ellipse().fill(orange).frame(width: w * 0.34, height: h * 0.12).offset(x: -w * 0.22, y: h * 0.44)     // patas
                Ellipse().fill(orange).frame(width: w * 0.34, height: h * 0.12).offset(x: w * 0.22, y: h * 0.44)
            }
            .frame(width: w, height: h)
        }
    }
}

/// Tarjeta de una computadora: logo, nombre, sistema y ruta, y botones para conectar o abrir su Deck.
struct HomeMachineCard: View {
    let name: String
    let detail: String
    let kind: HostKind
    let status: MachineStatus
    let viaTailscale: Bool
    /// Solo la PC: Linux y Windows, con el que está prendido marcado.
    let systems: [(HostKind, Bool)]
    let deck: (() -> Void)?
    let onConnect: () -> Void

    var body: some View {
        let on = status == .online
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 14) {
                OSLogo(kind: kind).frame(width: 58, height: 58).saturation(on ? 1 : 0.2)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(name).font(.title2.weight(.bold)).lineLimit(1)
                        Spacer(minLength: 6)
                        status.chip
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if on { Image(systemName: viaTailscale ? "network" : "house.fill").font(.caption2.weight(.bold)) }
                        Text(detail).font(.footnote).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    .opacity(0.7)
                }
            }
            if !systems.isEmpty {
                HStack(spacing: 8) {
                    ForEach(systems, id: \.0.label) { k, active in
                        HStack(spacing: 6) {
                            OSLogo(kind: k).frame(width: 20, height: 20)
                            Text(k == .linux ? "Linux" : "Windows").font(.subheadline.weight(.semibold))
                            if active { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(.white.opacity(active ? 0.55 : 0.18), in: Capsule())
                        .opacity(active || !on ? 1 : 0.55)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(systems.first { $0.1 }.map { "Prendida en \($0.0 == .linux ? "Linux" : "Windows")" } ?? "Apagada")
            }
            HStack(spacing: 10) {
                Button(action: onConnect) {
                    Label(on ? "Ver pantalla" : "¿Qué hago?", systemImage: on ? "play.display" : "questionmark.circle")
                        .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                }
                .buttonStyle(CardButtonStyle(prominent: on))
                if let deck {
                    Button(action: deck) { Label("Deck", systemImage: "square.grid.3x3.square").lineLimit(1).frame(maxWidth: .infinity) }
                        .buttonStyle(CardButtonStyle())
                        .disabled(!on).opacity(on ? 1 : 0.5)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OS.card.opacity(on ? 1 : 0.6), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(OS.cardStroke))
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .onTapGesture(perform: onConnect)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(name), \(detail)")
    }
}

/// Tarjeta de una computadora guardada a mano (Tailscale o IP).
struct HostCard: View {
    let host: HostEntry
    var recommended = false
    let action: () -> Void
    var body: some View {
        let kind = HostKind(host.name)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    OSLogo(kind: kind).frame(width: 56, height: 56)
                    Spacer()
                    if recommended { Chip(text: "RECOMENDADO", color: OS.ok, icon: "star.fill") }
                    Chip(text: host.isManual ? "GUARDADA" : "EN LÍNEA", color: host.isManual ? OS.ink.opacity(0.7) : OS.ok, dot: true)
                }
                Text(host.name).font(.title2.weight(.bold)).lineLimit(2).multilineTextAlignment(.leading)
                Chip(text: kind.label, color: kind.color, icon: kind.icon)
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(OS.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(OS.cardStroke))
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(CardPress())
        .accessibilityLabel("\(host.name), \(kind.label)")
    }
}

struct CardPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.98 : 1).opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Código de emparejamiento

/// 6 casillas grandes (3 + 3) con su propio teclado numérico en pantalla; también acepta el teclado físico.
/// No usa el teclado del sistema, así que en iPad no sale el teclado flotante encima de las instrucciones.
struct PairingCodeView: View {
    let hostName: String
    let onSubmit: (String) -> Void
    let onCancel: () -> Void
    @State private var code = ""
    @State private var sent = false
    @FocusState private var keysFocused: Bool

    var body: some View {
        CenteredCard {
            Image(systemName: "lock.shield.fill").font(.system(size: 40)).foregroundStyle(HostKind(hostName).color)
            VStack(spacing: 6) {
                Text("Emparejar con \(hostName)").font(.title2.weight(.bold)).multilineTextAlignment(.center)
                Text("Escribe el código de 6 números. \(HostKind(hostName).codeHint)")
                    .multilineTextAlignment(.center).opacity(0.7)
            }
            codeBoxes.padding(.vertical, 6)
            numberPad
            Button("Cancelar", action: onCancel).buttonStyle(CardButtonStyle())
        }
        .focusable()
        .focused($keysFocused)
        .focusEffectDisabled()
        .onKeyPress(characters: .decimalDigits) { press in
            press.characters.forEach { type($0) }
            return .handled
        }
        .onKeyPress(.delete) { backspace(); return .handled }
        .onKeyPress(.escape) { onCancel(); return .handled }
        .onAppear { keysFocused = true }
    }

    private var codeBoxes: some View {
        HStack(spacing: 10) {
            ForEach(0..<3) { box($0) }
            Capsule().fill(OS.ink.opacity(0.35)).frame(width: 14, height: 4)
            ForEach(3..<6) { box($0) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Código: \(code.isEmpty ? "vacío" : code.map(String.init).joined(separator: " "))")
    }

    private func box(_ i: Int) -> some View {
        let chars = Array(code)
        let current = i == chars.count && !sent
        return RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(.white.opacity(i < chars.count ? 0.7 : 0.4))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(OS.ink.opacity(current ? 0.85 : 0.12), lineWidth: current ? 2.5 : 1)
            }
            .overlay {
                if i < chars.count {
                    Text(String(chars[i])).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                }
            }
            .frame(width: 48, height: 62)
    }

    private var numberPad: some View {
        let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "", "0", "⌫"]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(keys.indices, id: \.self) { i in
                let k = keys[i]
                if k.isEmpty {
                    Color.clear.frame(height: 58)
                } else {
                    Button {
                        if k == "⌫" { backspace() } else { type(Character(k)) }
                    } label: {
                        Group {
                            if k == "⌫" { Image(systemName: "delete.left").font(.title3.weight(.semibold)) }
                            else { Text(k).font(.system(size: 28, weight: .semibold, design: .rounded)) }
                        }
                        .frame(maxWidth: .infinity, minHeight: 58)
                        .background(.white.opacity(k == "⌫" ? 0.25 : 0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(k == "⌫" ? "Borrar" : k)
                }
            }
        }
        .frame(maxWidth: 340)
        .disabled(sent)
    }

    private func type(_ c: Character) {
        guard !sent, c.isNumber, code.count < 6 else { return }
        code.append(c)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if code.count == 6 {
            sent = true
            onSubmit(code)
            // Si el código estaba mal y esta pantalla sigue, deja escribir otro.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { code = ""; sent = false }
        }
    }

    private func backspace() {
        guard !sent, !code.isEmpty else { return }
        code.removeLast()
    }
}
