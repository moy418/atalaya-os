import SwiftUI
import AtalayaKit

struct ControlBar: View {
    @ObservedObject var model: ViewerModel
    let vertical: Bool
    /// Horizontal: flota translúcida sobre la pantalla en vez de ocupar su propia franja negra.
    var floating = false
    /// Botón para esconderla (solo flotando).
    var onHide: (() -> Void)? = nil

    private var agentActive: Bool { model.agent.controlling && !model.agent.paused }

    var body: some View {
        let gap: CGFloat = floating ? 6 : 10
        let layout = vertical ? AnyLayout(VStackLayout(spacing: gap)) : AnyLayout(HStackLayout(spacing: gap))
        layout {
            if let onHide {
                BarButton(symbol: "chevron.right", label: "Esconder controles", caption: "Esconder",
                          tint: .white.opacity(0.75), quiet: true, action: onHide)
            }
            // Solo lo de todos los días: Teclado, Apps y ···. Lo demás vive en el menú ···; Dictar y el agente
            // salen aquí solo mientras están activos (para poder pararlos de un toque).
            if model.agent.controlling { agentControl }
            if !floating { Spacer(minLength: 4) }
            if model.dictation.active {
                BarButton(symbol: "mic.fill", label: "Dejar de dictar", caption: "Dictando", tint: .orange) { model.dictation.toggle() }
            }
            if model.micOn {
                MicBarButton(model: model)
            }
            BarButton(symbol: "keyboard", label: model.keyboardVisible ? "Ocultar teclado" : "Teclado", caption: "Teclado",
                      tint: model.keyboardVisible ? .orange : .white) { model.setKeyboard(!model.keyboardVisible) }
            BarButton(symbol: "square.grid.2x2.fill", label: "Apps", caption: "Apps", action: model.openHome)
            SessionMenu(model: model)
        }
        // Botones con nombre (como las teclas de la app): ícono arriba, palabra abajo; 56 pt de alto.
        .environment(\.barButtonSize, 56)
        .padding(.horizontal, vertical ? 7 : 14)
        .padding(.vertical, vertical ? 9 : 5)
        .frame(width: vertical ? 78 : nil, height: vertical ? nil : 68)
        .frame(maxWidth: vertical || floating ? nil : .infinity, maxHeight: vertical && !floating ? .infinity : nil)
        .background {
            if floating {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
            } else {
                Color.black
            }
        }
    }

    /// The agent button; while an agent has control it also shows a pause / resume button right there.
    @ViewBuilder
    private var agentControl: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            BarButton(symbol: "sparkles", label: "Agente", caption: "Agente", tint: model.agent.controlling ? .orange : .white) {
                model.showAgent = true
            }
            if model.agent.controlling {
                if model.agent.paused {
                    BarButton(symbol: "play.fill", label: "Reanudar agente", caption: "Seguir", tint: .orange, action: model.resumeAgent)
                } else {
                    BarButton(symbol: "pause.fill", label: "Pausar agente", caption: "Pausar", tint: .orange, action: model.pauseAgent)
                }
                if !vertical, let latest = model.agentLines.last ?? model.agent.reason {
                    Text(latest)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: 180, alignment: .leading)
                        .onTapGesture { model.showAgent = true }
                }
            }
        }
    }
}

struct BarButton: View {
    let symbol: String
    let label: String
    var caption: String? = nil
    var tint: Color = .white
    /// Sin fondo (p. ej. Esconder): pesa menos que las acciones.
    var quiet = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            BarTileLabel(symbol: symbol, caption: caption, tint: tint, quiet: quiet)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .help(label)                 // nombre al pasar el puntero (iPad con trackpad)
        .accessibilityLabel(label)
    }
}

/// La cara de un botón de la barra: ícono arriba y su nombre abajo, en un cuadro redondeado de 64×56.
struct BarTileLabel: View {
    let symbol: String
    var caption: String?
    var tint: Color = .white
    var quiet = false
    var fill: Color? = nil
    @Environment(\.barButtonSize) private var size

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: caption == nil ? size * 0.4 : 20, weight: .semibold))
                .frame(height: 24)
            if let caption {
                Text(caption).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .foregroundStyle(tint)
        .frame(width: 64, height: caption == nil || quiet ? 44 : size)
        .background(quiet ? Color.clear : (fill ?? Color.white.opacity(0.13)),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Mientras tu micrófono va a la computadora: botón rojo con el nivel de tu voz; tocarlo lo apaga.
struct MicBarButton: View {
    @ObservedObject var model: ViewerModel

    var body: some View {
        Button(action: model.toggleMic) {
            VStack(spacing: 3) {
                MicLevelBars(level: model.micLevel).frame(height: 24)
                Text("Mic").font(.caption2.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(width: 64, height: 56)
            .background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel("Micrófono prendido")
        .accessibilityHint("Toca para apagarlo")
    }
}

/// Cinco barritas que suben con la voz (sin animación con Reducir movimiento).
struct MicLevelBars: View {
    let level: Float
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Escala casi logarítmica: la voz normal (pico 0.05–0.5) llena la mitad o más.
        let l = level <= 0 ? 0 : max(0, min(1, (log10(Double(level)) + 2.2) / 2.0))
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(0..<5, id: \.self) { i in
                let shape: [Double] = [0.45, 0.75, 1, 0.75, 0.45]
                let h = 5 + 17 * max(0.08, l * shape[i])
                Capsule().frame(width: 3.5, height: h)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: level)
        .accessibilityHidden(true)
    }
}

/// Aviso fijo arriba mientras el micrófono de la iPad es el de la computadora (como el punto naranja de iOS,
/// pero con lo que pasa): punto rojo, "Tu micrófono está en la Mac" y el nivel. Tocarlo lo apaga.
struct MicLivePill: View {
    @ObservedObject var model: ViewerModel
    private var hostName: String {
        if case .streaming(let n) = model.phase, !n.isEmpty { return n }
        return "la computadora"
    }

    var body: some View {
        Button(action: model.toggleMic) {
            HStack(spacing: 8) {
                Circle().fill(.red).frame(width: 9, height: 9)
                Image(systemName: "mic.fill").font(.subheadline.weight(.semibold))
                Text("Micrófono en \(hostName)").font(.subheadline.weight(.semibold)).lineLimit(1)
                MicLevelBars(level: model.micLevel).frame(height: 22)
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14).frame(minHeight: 40)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.red.opacity(0.7), lineWidth: 1.5))
            .environment(\.colorScheme, .dark)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel("Micrófono prendido, se oye en \(hostName)")
        .accessibilityHint("Toca para apagarlo")
    }
}

struct RemoteScreen: UIViewRepresentable {
    let view: RemoteScreenView
    func makeUIView(context: Context) -> RemoteScreenView { view }
    func updateUIView(_ uiView: RemoteScreenView, context: Context) {}
}

/// Animated edge glow while an agent is in control.
struct AgentGlow: View {
    @State private var phase = false

    var body: some View {
        RoundedRectangle(cornerRadius: 44, style: .continuous)
            .strokeBorder(
                AngularGradient(colors: [.orange, .pink, .purple, .blue, .orange], center: .center,
                                angle: .degrees(phase ? 360 : 0)),
                lineWidth: 5)
            .shadow(color: .orange.opacity(0.8), radius: 12)
            .onAppear {
                withAnimation(.linear(duration: 4).repeatForever(autoreverses: false)) { phase = true }
            }
    }
}

struct AgentBanner: View {
    @ObservedObject var model: ViewerModel
    @State private var expanded = false

    private var name: String { model.agent.agentName ?? "Agente" }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: model.agent.paused ? "pause.circle.fill" : "sparkles")
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.agent.paused ? "\(name) en pausa" : "\(name) está trabajando")
                        .font(.subheadline.bold())
                    // What it is doing right now: its latest call, or the reason it gave.
                    if let latest = model.agentLines.last ?? model.agent.reason {
                        Text(latest).font(.caption.monospaced()).lineLimit(1)
                    }
                }
                .onTapGesture { withAnimation { expanded.toggle() } }
                Group {
                    if model.agent.paused {
                        Button("Reanudar", action: model.resumeAgent)
                    } else {
                        Button("Pausar", action: model.pauseAgent)
                    }
                    if model.agent.hasOwnDisplay == true {
                        Button(model.watchingAgent ? "Mi pantalla" : "Ver la suya") {
                            model.watchAgent(!model.watchingAgent)
                        }
                    }
                }
                .font(.subheadline.bold())
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            if expanded {
                ForEach(Array(model.agentLines.suffix(6).enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption.monospaced()).lineLimit(1).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .frame(maxWidth: 480, alignment: .leading)
    }
}

extension EnvironmentValues {
    /// Tamaño de los botones redondos de la barra (más chicos cuando flota en horizontal).
    @Entry var barButtonSize: CGFloat = 48
}

struct SessionMenu: View {
    @ObservedObject var model: ViewerModel

    var body: some View {
        // Por temas, en secciones y submenús cortos (HIG: menús breves, lo más usado arriba, destructivo al final).
        // Corto: lo más usado arriba, los ajustes juntos en un submenú y Desconectar al final.
        Menu {
            Section {
                Button(action: model.openMenus) { Label("Menús de la app", systemImage: "filemenu.and.selection") }
                Button { model.dictation.toggle() } label: {
                    Label(model.dictation.active ? "Dejar de dictar" : "Dictar", systemImage: "mic")
                }
                if model.hostTakesMic {
                    Button(action: model.toggleMic) {
                        Label(model.micOn ? "Apagar micrófono" : "Usar mi micrófono en la computadora",
                              systemImage: model.micOn ? "mic.slash" : "mic.and.signal.meter")
                    }
                }
                if model.hostSendsAudio {
                    Button(action: model.toggleAudio) {
                        Label(model.audioOn ? "Silenciar" : "Activar sonido",
                              systemImage: model.audioOn ? "speaker.slash" : "speaker.wave.2")
                    }
                }
                Button(action: model.pasteToMac) { Label("Pegar en la computadora", systemImage: "doc.on.clipboard") }
            }
            Section {
                Menu {
                    Picker(selection: Binding(get: { model.density }, set: { model.setDensity($0) })) {
                        Text("Grande").tag(2.0)
                        Text("Mediano").tag(1.5)
                        Text("Chico").tag(1.0)
                    } label: {
                        Label("Tamaño", systemImage: "textformat.size")
                    }
                    .pickerStyle(.menu)
                    Toggle(isOn: $model.trackpadPad) { Label("Panel de trackpad", systemImage: "hand.point.up.left") }
                    Toggle(isOn: $model.trackpadMode) { Label("Toda la pantalla como trackpad", systemImage: "rectangle.and.hand.point.up.left") }
                    Toggle(isOn: $model.showAppKeys) { Label("Teclas de la app", systemImage: "command.square") }
                    Toggle(isOn: $model.autoKeyboard) { Label("Teclado al tocar un campo de texto", systemImage: "character.cursor.ibeam") }
                    Button(action: model.copyFromMac) { Label("Copiar de la computadora", systemImage: "arrow.down.doc") }
                    Button { model.showAgent = true } label: { Label("Agente", systemImage: "sparkles") }
                    Button { model.showGestures = true } label: { Label("Gestos", systemImage: "hand.draw") }
                    Button { model.controlsHidden = true; model.showGestureToast("Toca con 4 dedos para ver los controles") } label: {
                        Label("Ocultar controles", systemImage: "rectangle.expand.vertical")
                    }
                } label: {
                    Label("Ajustes", systemImage: "gearshape")
                }
            }
            Section {
                Button(role: .destructive, action: model.disconnect) { Label("Desconectar", systemImage: "xmark.circle") }
            }
        } label: {
            BarTileLabel(symbol: "ellipsis", caption: "Más")
        }
        .menuOrder(.fixed)
        .hoverEffect(.highlight)
        .accessibilityLabel("Más opciones")
    }
}

/// Keys the on-screen keyboard lacks. Modifiers are sticky: tap ⌘ then "c" to send ⌘C.
struct KeyBar: View {
    @ObservedObject var model: ViewerModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                // La barra de controles queda detrás del teclado, así que cerrarlo vive aquí.
                Button { model.setKeyboard(false) } label: {
                    KeyFace(symbol: "keyboard.chevron.compact.down", caption: "Listo")
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.roundedRectangle(radius: 14)).tint(.orange)
                .accessibilityLabel("Ocultar teclado")
                Button { model.showAppKeys.toggle() } label: {
                    KeyFace(symbol: "command.square", caption: "Atajos")
                }
                .keyStyle(on: model.showAppKeys)
                .accessibilityLabel(model.showAppKeys ? "Ocultar atajos de la app" : "Atajos de la app")

                group
                key("escape", "Esc", "Escape") { model.tapKey("escape") }
                key("arrow.right.to.line", "Tab", "Tabulador") { model.tapKey("tab") }

                group
                sticky("command", "Comando", .command)
                sticky("option", "Opción", .option)
                sticky("control", "Control", .control)
                sticky("shift", "Mayús", .shift)

                group
                arrows
                key("delete.right", "Suprimir", "Suprimir") { model.tapKey("forwarddelete") }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .background(.ultraThinMaterial)
    }

    /// Separador entre grupos de teclas.
    private var group: some View {
        Divider().frame(height: 36).padding(.horizontal, 4)
    }

    /// Las cuatro flechas juntas, como en el teclado de la Mac: ↑ arriba, ← ↓ → abajo.
    private var arrows: some View {
        HStack(spacing: 4) {
            arrow("arrow.left", "left", "Izquierda")
            VStack(spacing: 4) {
                arrow("arrow.up", "up", "Arriba", half: true)
                arrow("arrow.down", "down", "Abajo", half: true)
            }
            arrow("arrow.right", "right", "Derecha")
        }
    }

    private func arrow(_ symbol: String, _ keyName: String, _ label: String, half: Bool = false) -> some View {
        Button { model.tapKey(keyName) } label: {
            Image(systemName: symbol).font(.body.weight(.semibold))
                .frame(width: 44, height: half ? 24 : 52)
        }
        .buttonStyle(.bordered).buttonBorderShape(.roundedRectangle(radius: half ? 10 : 14))
        .buttonRepeatBehavior(.enabled)       // mantener presionado repite, como en un teclado
        .hoverEffect(.highlight)
        .accessibilityLabel(label)
    }

    private func key(_ symbol: String, _ caption: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { KeyFace(symbol: symbol, caption: caption) }
            .keyStyle(on: false)
            .accessibilityLabel(label)
    }

    /// Las teclas modificadoras se quedan pegadas: toca Comando y luego "c" para mandar ⌘C.
    private func sticky(_ symbol: String, _ caption: String, _ m: KeyModifiers) -> some View {
        let on = model.stickyModifiers.contains(m)
        return Button { model.toggleSticky(m) } label: { KeyFace(symbol: symbol, caption: caption) }
            .keyStyle(on: on)
            .accessibilityLabel(caption)
            .accessibilityValue(on ? "Pegada" : "")
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Ícono arriba y nombre abajo, igual que las teclas de la app.
private struct KeyFace: View {
    let symbol: String
    let caption: String
    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.body.weight(.semibold)).frame(height: 22)
            Text(caption).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(minWidth: 56, minHeight: 52)
    }
}

private extension View {
    /// Prendida (modificador pegado, atajos a la vista): naranja lleno; si no, el botón con borde normal.
    @ViewBuilder func keyStyle(on: Bool) -> some View {
        if on {
            self.buttonStyle(.borderedProminent).buttonBorderShape(.roundedRectangle(radius: 14)).tint(.orange)
                .hoverEffect(.highlight)
        } else {
            self.buttonStyle(.bordered).buttonBorderShape(.roundedRectangle(radius: 14)).hoverEffect(.highlight)
        }
    }
}

/// App drawer: what is open on the Mac, then every installed app, with search.
/// Tapping one brings its window to this screen, filling it.

// MARK: - Trackpad (panel de vidrio para no necesitar mouse)
//
// Un dedo: mueve el puntero (relativo, con aceleración). Tocar: clic. Dos toques: doble clic.
// Tocar con 2 dedos: clic derecho; con 3: clic del medio. Dos toques y arrastrar: arrastre.
// Mantener: clic sostenido (y mover arrastra). Dos dedos arrastrando: scroll.
// El panel nunca toma el teclado: el teclado Bluetooth y el de pantalla siguen yendo a la computadora.

final class TrackpadSurfaceView: UIView {
    weak var screen: RemoteScreenView?

    private var active: [UITouch: CGPoint] = [:]
    private var maxTouches = 0
    private var startTime: CFTimeInterval = 0
    private var travel: CGFloat = 0
    private var lastTapEnd: CFTimeInterval = 0
    private var lastTapCount = 0
    private var dragArmed = false      // segundo toque justo después de un toque: arrastre
    private var dragging = false
    private var holding = false
    private var holdTimer: Timer?
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let medium = UIImpactFeedbackGenerator(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityLabel = "Trackpad"
        accessibilityHint = "Desliza un dedo para mover el puntero, toca para hacer clic, dos dedos para desplazar."
    }
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFirstResponder: Bool { false }

    private func centroid() -> CGPoint {
        let pts = Array(active.values)
        guard !pts.isEmpty else { return .zero }
        return CGPoint(x: pts.map(\.x).reduce(0, +) / CGFloat(pts.count), y: pts.map(\.y).reduce(0, +) / CGFloat(pts.count))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let wasEmpty = active.isEmpty
        for t in touches { active[t] = t.location(in: self) }
        maxTouches = max(maxTouches, active.count)
        guard wasEmpty else { holdTimer?.invalidate(); return }   // más dedos: ya no es clic sostenido
        light.prepare()
        startTime = CACurrentMediaTime()
        travel = 0
        maxTouches = active.count
        dragArmed = active.count == 1 && startTime - lastTapEnd < 0.3 && lastTapCount >= 1
        holdTimer?.invalidate()
        if active.count == 1 && !dragArmed {
            holdTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
                guard let self, self.active.count == 1, self.travel < 10, !self.dragging else { return }
                self.holding = true
                self.screen?.padButton(.left, down: true)
                self.medium.impactOccurred()
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let before = centroid()
        for t in touches where active[t] != nil { active[t] = t.location(in: self) }
        let after = centroid()
        let d = CGPoint(x: after.x - before.x, y: after.y - before.y)
        travel += hypot(d.x, d.y)
        if active.count >= 2 {
            guard maxTouches == 2 else { return }   // 3 dedos: solo clic del medio
            screen?.padScroll(dx: d.x, dy: d.y)
            return
        }
        if dragArmed && !dragging && travel > 3 {
            dragging = true
            screen?.padButton(.left, down: true)
            light.impactOccurred()
        }
        screen?.padMove(dx: d.x, dy: d.y)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { active[t] = nil }
        guard active.isEmpty else { return }
        holdTimer?.invalidate()
        let now = CACurrentMediaTime()
        if dragging || holding {
            screen?.padButton(.left, down: false)
            dragging = false; holding = false; dragArmed = false
            lastTapCount = 0
            return
        }
        let isTap = now - startTime < 0.3 && travel < 10
        if isTap {
            switch maxTouches {
            case 1:
                let count = dragArmed ? min(lastTapCount + 1, 3) : 1
                screen?.padClick(.left, count: count)
                lastTapCount = count
                lastTapEnd = now
            case 2:
                screen?.padClick(.right); lastTapCount = 0
            default:
                screen?.padClick(.middle); lastTapCount = 0
            }
            light.impactOccurred()
        } else {
            lastTapCount = 0
        }
        dragArmed = false
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { active[t] = nil }
        guard active.isEmpty else { return }
        holdTimer?.invalidate()
        if dragging || holding { screen?.padButton(.left, down: false) }
        dragging = false; holding = false; dragArmed = false; lastTapCount = 0
    }
}

struct TrackpadSurface: UIViewRepresentable {
    let screen: RemoteScreenView
    func makeUIView(context: Context) -> TrackpadSurfaceView {
        let v = TrackpadSurfaceView()
        v.screen = screen
        return v
    }
    func updateUIView(_ v: TrackpadSurfaceView, context: Context) { v.screen = screen }
}

/// Panel de trackpad: superficie de vidrio (Liquid Glass) con botones izquierdo y derecho opcionales.
struct TrackpadPanel: View {
    @ObservedObject var model: ViewerModel
    var compact = false

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                TrackpadSurface(screen: model.screenView)
                if !compact {
                    VStack(spacing: 4) {
                        Image(systemName: "hand.point.up.left").font(.title2)
                        Text("Trackpad").font(.footnote.weight(.semibold))
                    }
                    .foregroundStyle(.white.opacity(0.28))
                    .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .trackpadGlass(radius: 22)
            .overlay(alignment: .topTrailing) {
                Menu {
                    Toggle(isOn: $model.trackpadButtons) { Label("Botones izquierdo y derecho", systemImage: "rectangle.split.2x1") }
                    Button(role: .destructive) { model.trackpadPad = false } label: { Label("Quitar trackpad", systemImage: "xmark") }
                } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.bold)).foregroundStyle(.white.opacity(0.75))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Opciones del trackpad")
            }
            if model.trackpadButtons && !compact {
                HStack(spacing: 8) {
                    PadButton(title: "Izquierdo", button: .left, screen: model.screenView)
                    PadButton(title: "Derecho", button: .right, screen: model.screenView)
                }
                .frame(height: 48)
            }
        }
        .padding(8)
    }
}

/// Botón de mouse: aprieta al tocar y suelta al levantar (se puede sostener y mover con otro dedo en el panel).
private struct PadButton: View {
    let title: String
    let button: MouseButton
    let screen: RemoteScreenView
    @State private var down = false

    var body: some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .trackpadGlass(radius: 16, pressed: down)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !down else { return }
                    down = true
                    screen.padButton(button, down: true)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                .onEnded { _ in
                    down = false
                    screen.padButton(button, down: false)
                })
            .accessibilityElement()
            .accessibilityLabel("Botón \(title.lowercased())")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { screen.padClick(button) }
    }
}

private extension View {
    /// Liquid Glass en iOS 26 o más nuevo; material translúcido antes.
    @ViewBuilder func trackpadGlass(radius: CGFloat, pressed: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(iOS 26.0, *) {
            self.glassEffect(pressed ? .regular.tint(.white.opacity(0.25)).interactive() : .regular.interactive(), in: shape)
        } else {
            self.background(pressed ? AnyShapeStyle(Color.white.opacity(0.25)) : AnyShapeStyle(.ultraThinMaterial), in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.15)))
        }
    }
}
