import SwiftUI
import AtalayaKit

// MARK: - App keys

/// One finger-sized shortcut key for the app in front on the Mac.
struct AppKey: Identifiable {
    let label: String
    let symbol: String?
    let key: String
    let modifiers: KeyModifiers
    var id: String { label }
    /// "⌘⇧N" para VoiceOver y el puntero.
    var shortcutText: String {
        var t = ""
        if modifiers.contains(.control) { t += "⌃" }
        if modifiers.contains(.option) { t += "⌥" }
        if modifiers.contains(.shift) { t += "⇧" }
        if modifiers.contains(.command) { t += "⌘" }
        let names = ["space": "Espacio", "up": "↑", "down": "↓", "left": "←", "right": "→", "tab": "Tab", "delete": "⌫", "escape": "Esc"]
        return t + (names[key] ?? key.uppercased())
    }

    init(_ label: String, _ symbol: String? = nil, _ key: String, _ modifiers: KeyModifiers = [.command]) {
        self.label = label
        self.symbol = symbol
        self.key = key
        self.modifiers = modifiers
    }

    // Pocas teclas por app, las que más se usan, con nombre en español (el ícono solo no se entiende).
    private static let browser: [AppKey] = [
        AppKey("Atrás", "chevron.left", "["), AppKey("Recargar", "arrow.clockwise", "r"),
        AppKey("Dirección", "link", "l"), AppKey("Nueva pestaña", "plus.square.on.square", "t"),
        AppKey("Otra pestaña", "arrow.right.square", "tab", [.control]), AppKey("Cerrar pestaña", "xmark.square", "w"),
        AppKey("Buscar aquí", "text.magnifyingglass", "f")
    ]
    private static let terminal: [AppKey] = [
        AppKey("Parar", "stop.circle", "c", [.control]), AppKey("Anterior", "arrow.up", "up", []),
        AppKey("Buscar", "clock.arrow.circlepath", "r", [.control]), AppKey("Limpiar", "eraser", "k"),
        AppKey("Copiar", "doc.on.doc", "c"), AppKey("Pegar", "doc.on.clipboard", "v"),
        AppKey("Nueva pestaña", "plus.square.on.square", "t")
    ]
    private static let general: [AppKey] = [
        AppKey("Buscar", "magnifyingglass", "space"), AppKey("Ventanas", "rectangle.3.group", "up", [.control]),
        AppKey("Deshacer", "arrow.uturn.backward", "z"), AppKey("Copiar", "doc.on.doc", "c"),
        AppKey("Pegar", "doc.on.clipboard", "v"), AppKey("Cerrar ventana", "xmark.square", "w")
    ]
    private static let sets: [String: [AppKey]] = [
        "com.apple.finder": [
            AppKey("Atrás", "chevron.left", "["), AppKey("Carpeta de arriba", "arrow.up.doc", "up"),
            AppKey("Nueva carpeta", "folder.badge.plus", "n", [.command, .shift]), AppKey("Buscar", "magnifyingglass", "f"),
            AppKey("Ir a…", "arrow.turn.down.right", "g", [.command, .shift]), AppKey("Info", "info.circle", "i"),
            AppKey("A la papelera", "trash", "delete")
        ],
        "com.apple.systempreferences": [
            AppKey("Atrás", "chevron.left", "["), AppKey("Buscar ajuste", "magnifyingglass", "f"),
            AppKey("Cerrar", "xmark.square", "w")
        ],
        "com.apple.iWork.Keynote": [
            AppKey("Presentar", "play.fill", "p", [.command, .option]), AppKey("Nueva diapositiva", "plus.rectangle", "n", [.command, .shift]),
            AppKey("Duplicar", "plus.square.on.square", "d"), AppKey("Deshacer", "arrow.uturn.backward", "z"),
            AppKey("Salir", "xmark", "escape", [])
        ],
        "com.apple.mail": [
            AppKey("Nuevo", "square.and.pencil", "n"), AppKey("Responder", "arrowshape.turn.up.left", "r"),
            AppKey("A todos", "arrowshape.turn.up.left.2", "r", [.command, .shift]),
            AppKey("Reenviar", "arrowshape.turn.up.right", "f", [.command, .shift]),
            AppKey("Enviar", "paperplane.fill", "d", [.command, .shift]),
            AppKey("Revisar correo", "tray.and.arrow.down", "n", [.command, .shift])
        ],
        "com.apple.Notes": [
            AppKey("Nueva nota", "square.and.pencil", "n"), AppKey("Lista", "checklist", "l", [.command, .shift]),
            AppKey("Negritas", "bold", "b"), AppKey("Título", "textformat.size", "t", [.command, .shift]),
            AppKey("Buscar", "magnifyingglass", "f", [.command, .option]), AppKey("Deshacer", "arrow.uturn.backward", "z")
        ],
        "com.apple.dt.Xcode": [
            AppKey("Correr", "play.fill", "r"), AppKey("Parar", "stop.fill", "."), AppKey("Compilar", "hammer.fill", "b"),
            AppKey("Abrir rápido", "magnifyingglass", "o", [.command, .shift]), AppKey("Navegador", "sidebar.left", "0"),
            AppKey("Consola", "terminal", "y", [.command, .shift])
        ]
    ]
    private static let browsers: Set<String> = ["com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox",
                                                "company.thebrowser.Browser", "com.microsoft.edgemac",
                                                "com.brave.Browser", "io.gitlab.librewolf-community"]
    private static let terminals: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
                                                 "dev.warp.Warp-Stable", "net.kovidgoyal.kitty"]

    static func keys(for bundleID: String?) -> [AppKey] {
        guard let bundleID else { return general }
        if browsers.contains(bundleID) { return browser }
        if terminals.contains(bundleID) { return terminal }
        return sets[bundleID] ?? general
    }
}

struct AppKeyBar: View {
    @ObservedObject var model: ViewerModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if let name = model.frontApp?.name {
                    Text(name).font(.subheadline.bold()).foregroundStyle(.secondary).padding(.trailing, 2)
                }
                ForEach(AppKey.keys(for: model.frontApp?.bundleID)) { key in
                    Button { model.press(key) } label: {
                        VStack(spacing: 3) {
                            Image(systemName: key.symbol ?? "keyboard").font(.body.weight(.semibold)).frame(height: 22)
                            Text(key.label).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(minWidth: 64, minHeight: 52)
                        .padding(.horizontal, 6)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.roundedRectangle(radius: 14))
                    .hoverEffect(.highlight)
                    .accessibilityLabel(key.label)
                    .accessibilityHint("Atajo \(key.shortcutText)")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .background(.ultraThinMaterial)
    }
}
