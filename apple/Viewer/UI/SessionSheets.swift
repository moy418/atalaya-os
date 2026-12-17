import SwiftUI
import AtalayaKit

struct HomeScreen: View {
    @ObservedObject var model: ViewerModel
    @State private var search = ""
    @ScaledMetric(relativeTo: .body) private var cell: CGFloat = 88
    private var columns: [GridItem] { [GridItem(.adaptive(minimum: cell), spacing: 18)] }

    private func matches(_ name: String) -> Bool {
        search.isEmpty || name.localizedCaseInsensitiveContains(search)
    }

    var body: some View {
        let running = model.apps.filter { matches($0.name) }
        let installed = model.installedApps.filter { matches($0.name) }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !running.isEmpty {
                        Text("Abiertas").font(.headline)
                        LazyVGrid(columns: columns, spacing: 22) {
                            ForEach(running) { app in
                                Button { model.open(app) } label: {
                                    AppIcon(name: app.name, icon: app.icon, dot: app.onWorkspace)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Text("Todas las apps").font(.headline).padding(.top, running.isEmpty ? 0 : 8)
                    if model.installedApps.isEmpty {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
                    } else if installed.isEmpty {
                        Text("Ninguna app coincide con \u{201C}\(search)\u{201D}.").foregroundStyle(.secondary)
                    } else {
                        LazyVGrid(columns: columns, spacing: 22) {
                            ForEach(installed) { app in
                                Button { model.launch(app) } label: {
                                    AppIcon(name: app.name, icon: app.icon, dot: false)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(20)
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar apps")
            .navigationTitle("Apps de la computadora")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { model.showHome = false } } }
        }
    }
}

struct AppIcon: View {
    let name: String
    let icon: Data?
    let dot: Bool

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let icon, let image = UIImage(data: icon) {
                        Image(uiImage: image).resizable().interpolation(.high)
                    } else {
                        RoundedRectangle(cornerRadius: 14).fill(.gray.opacity(0.4))
                    }
                }
                .frame(width: 64, height: 64)
                if dot {
                    Circle().fill(.orange).frame(width: 10, height: 10).offset(x: 2, y: 2)
                }
            }
            Text(name).font(.footnote).lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: 92)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(dot ? "En esta pantalla" : "")
        .accessibilityAddTraits(.isButton)
    }
}

struct TopButton: View {
    let symbol: String
    let label: String
    var tint: Color = .white
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(tint)
                .padding(9)
                .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel(label)
    }
}

/// Shows what is being heard while dictating; Done types it on the Mac.
struct DictationPill: View {
    @ObservedObject var dictation: Dictation

    var body: some View {
        if dictation.active {
            HStack(spacing: 10) {
                Image(systemName: "waveform").symbolEffect(.variableColor.iterative).foregroundStyle(.orange)
                Text(dictation.transcript.isEmpty ? "Escuchando\u{2026}" : dictation.transcript)
                    .font(.callout).lineLimit(3)
                Spacer(minLength: 4)
                Button("Cancelar", action: dictation.cancel).font(.subheadline).buttonStyle(.bordered)
                Button("Listo", action: dictation.stop).font(.subheadline.bold()).buttonStyle(.borderedProminent).tint(.orange)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        } else if let error = dictation.error {
            Text(error)
                .font(.footnote)
                .padding(10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.bottom, 8)
                .onTapGesture { dictation.error = nil }
        }
    }
}

/// The active Mac app's menu bar as native, finger-sized iOS lists.
struct MenuSheet: View {
    @ObservedObject var model: ViewerModel

    var body: some View {
        NavigationStack {
            Group {
                if let bar = model.menuBar {
                    if bar.menus.isEmpty {
                        ContentUnavailableView("Sin menús", systemImage: "filemenu.and.selection",
                                               description: Text("Primero abre una app en esta pantalla."))
                    } else {
                        List(bar.menus) { menu in
                            NavigationLink(value: menu) {
                                Text(menu.title).font(.body.weight(.medium)).padding(.vertical, 4)
                            }
                        }
                        .navigationTitle(bar.appName)
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { model.showMenus = false } } }
            .navigationDestination(for: RemoteMenuItem.self) { menu in
                MenuItemsList(menu: menu, model: model)
            }
        }
    }
}

struct MenuItemsList: View {
    let menu: RemoteMenuItem
    @ObservedObject var model: ViewerModel

    var body: some View {
        List {
            ForEach(sections, id: \.first?.id) { section in
                Section {
                    ForEach(section) { item in row(item) }
                }
            }
        }
        .navigationTitle(menu.title)
    }

    /// Mac separators become iOS list sections.
    private var sections: [[RemoteMenuItem]] {
        var result: [[RemoteMenuItem]] = [[]]
        for item in menu.children ?? [] {
            if item.isSeparator {
                if !(result.last?.isEmpty ?? true) { result.append([]) }
            } else {
                result[result.count - 1].append(item)
            }
        }
        return result.filter { !$0.isEmpty }
    }

    @ViewBuilder
    private func row(_ item: RemoteMenuItem) -> some View {
        if let children = item.children, !children.isEmpty {
            NavigationLink(value: item) {
                Text(item.title)
            }
            .disabled(!item.enabled)
        } else {
            Button {
                model.pick(item)
            } label: {
                HStack {
                    Image(systemName: "checkmark").opacity(item.checked ? 1 : 0).foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Text(item.title).foregroundStyle(item.enabled ? .primary : .secondary)
                    Spacer()
                    if let s = item.shortcut {
                        Text(s).font(.callout.monospaced()).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .disabled(!item.enabled)
            .accessibilityAddTraits(item.checked ? .isSelected : [])
            .accessibilityValue(item.shortcut ?? "")
        }
    }
}

// MARK: - Agent

/// Everything about agents in one place: who has control, what it did, and how to connect one.
struct AgentSheet: View {
    @ObservedObject var model: ViewerModel
    @State private var copied = false

    private var name: String { model.agent.agentName ?? "Agente" }

    var body: some View {
        NavigationStack {
            List {
                Section("Estado") {
                    if model.agent.controlling {
                        Label(model.agent.paused ? "\(name) está en pausa" : "\(name) está trabajando",
                              systemImage: model.agent.paused ? "pause.circle.fill" : "sparkles")
                        if let reason = model.agent.reason {
                            Text(reason).font(.callout).foregroundStyle(.secondary)
                        }
                        if model.agent.paused {
                            Button("Reanudar", action: model.resumeAgent)
                        } else {
                            Button("Pausar", action: model.pauseAgent)
                        }
                        if model.agent.hasOwnDisplay == true {
                            Button(model.watchingAgent ? "Volver a mi pantalla" : "Ver su pantalla") {
                                model.watchAgent(!model.watchingAgent)
                                model.showAgent = false
                            }
                        }
                        Button("Recuperar el control", role: .destructive, action: model.takeBackControl)
                    } else {
                        Label("Ningún agente tiene el control", systemImage: "moon.zzz")
                            .foregroundStyle(.secondary)
                        Text("Cuando un agente pida el control, aquí te llega el aviso para permitirlo o no.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }

                if !model.agentLines.isEmpty {
                    Section("Acciones recientes") {
                        ForEach(Array(model.agentLines.reversed().enumerated()), id: \.offset) { _, line in
                            Text(line).font(.caption.monospaced()).lineLimit(2)
                        }
                    }
                }

                Section {
                    Button {
                        model.copyAgentSetup()
                        copied = true
                    } label: {
                        Label(copied ? "Copiado al portapapeles de la computadora" : "Copiar el comando de instalación a la computadora",
                              systemImage: copied ? "checkmark.circle.fill" : "doc.on.clipboard")
                    }
                } header: {
                    Text("Conectar Claude Code")
                } footer: {
                    Text("Luego abre la Terminal en la computadora y pega (\u{2318}V o Ctrl+Shift+V). Después pídele a Claude Code que use atalaya, por ejemplo: \u{201C}Usa atalaya para abrir el navegador y ver el clima.\u{201D} Otros clientes MCP pueden usar la dirección que muestra Atalaya en la computadora.")
                }
            }
            .navigationTitle("Agente")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Hoja de ayuda: qué hace cada gesto en la pantalla de la computadora.
struct GesturesSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let rows: [(String, String, String)] = [
        ("hand.tap", "Tocar", "Clic (dos o tres toques seguidos = doble o triple clic)"),
        ("hand.point.up.left", "Mantener y mover", "Arrastrar"),
        ("hand.tap", "Tocar con 2 dedos", "Clic derecho"),
        ("arrow.up.and.down", "Deslizar con 2 dedos", "Desplazarse"),
        ("plus.magnifyingglass", "Pellizcar con 2 dedos", "Acercar la imagen aquí (no cambia nada en la PC)"),
        ("arrow.down.right.and.arrow.up.left", "Pellizcar con 3 dedos", "Cerrar la ventana"),
        ("arrow.up.left.and.arrow.down.right", "Abrir con 3 dedos", "Pantalla completa"),
        ("arrow.left.and.right", "Deslizar con 3 dedos ← →", "Cambiar de escritorio"),
        ("arrow.up", "Deslizar con 3 dedos hacia arriba", "Apps: ventanas abiertas y abrir apps"),
        ("arrow.down", "Deslizar con 3 dedos hacia abajo", "Minimizar"),
        ("hand.tap", "Tocar con 3 dedos", "Clic del medio"),
        ("square.grid.2x2", "Tocar con 4 dedos", "Menú de la PC (si ocultaste los controles, los vuelve a mostrar)"),
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(rows, id: \.1) { r in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: r.0).font(.title3).frame(width: 30).foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.1).font(.body.weight(.semibold))
                                Text(r.2).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } footer: {
                    Text("Los gestos de 4 y 5 dedos del iPad (volver a Inicio, cambiar de app) pueden ganarle a Atalaya. Si te estorban, apágalos en Ajustes → Multitarea y gestos.")
                }
            }
            .navigationTitle("Gestos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
        }
    }
}
