import SwiftUI
import AtalayaKit

/// One sheet per computer: every way to open it, and the route to use.
struct MachineSheet: View {
    @ObservedObject var model: ViewerModel
    @ObservedObject var browser: HostBrowser
    @ObservedObject var store: MachineStore
    let initial: Machine
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var confirmRemove = false

    /// Always the newest saved copy, so route changes show right away.
    private var m: Machine { store.machine(id: initial.id) ?? initial }
    private var saved: Bool { store.isSaved(m) }
    private var online: Bool { browser.discovered.contains { $0.name == m.bonjourName } }
    private var anyRoute: Bool { Route.allCases.contains { model.hasRoute(m, $0) } }

    var body: some View {
        NavigationStack {
            List {
                Section { header }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())

                Section {
                    wayRow("Screen", "See and control its screen", "play.display") { open(.screen) }
                    wayRow("Screen and agent", "Watch an AI agent (MCP) work and approve what it asks", "sparkles") { open(.agent) }
                    if let deck = ViewerHooks.openDeck {
                        wayRow("Deck", "Buttons and shortcuts for this computer", "square.grid.3x3.square") {
                            let profile = ConnectionsView.deckProfile(m.kind)
                            dismiss()
                            deck(profile)
                        }
                    }
                } header: {
                    Text("Open with")
                } footer: {
                    if !anyRoute { Text("Add its Tailscale name or local address below to open it.") }
                }
                .disabled(!anyRoute)

                Section {
                    automaticRow
                    routeRow(.tailscale)
                    routeRow(.local)
                } header: {
                    Text("Route")
                } footer: {
                    Label(footer, systemImage: "lock.fill")
                }

                Section {
                    Button { editing = true } label: { Label("Edit name and addresses", systemImage: "pencil") }
                    if saved {
                        Button(role: .destructive) { confirmRemove = true } label: {
                            Label("Remove from Library", systemImage: "trash")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(LibraryBackground())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                }
            }
            .navigationDestination(isPresented: $editing) {
                MachineEditView(model: model, browser: browser, store: store, machine: m, isNew: false)
            }
            .confirmationDialog("Remove \(m.name) from the Library?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    store.remove(m)
                    dismiss()
                }
            } message: {
                Text(m.bonjourName == nil ? "You can add it again with +." : "It shows up again while it's on this network.")
            }
        }
        .presentationDetents([.fraction(0.85), .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: Parts

    private var header: some View {
        VStack(spacing: 8) {
            MachineGlyph(machine: m, size: 112)
            Text(m.name).font(.title2.weight(.bold)).multilineTextAlignment(.center).lineLimit(2)
            HStack(spacing: 6) {
                if online { Circle().fill(LibraryStyle.online).frame(width: 7, height: 7) }
                Text("\(m.kind.label.capitalized) · \(online ? "On this network" : saved ? "In your Library" : "Not saved yet")")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }

    private func wayRow(_ title: String, _ detail: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(LibraryStyle.accent.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .listRowBackground(Rectangle().fill(.ultraThinMaterial))
    }

    private var automaticRow: some View {
        HStack(spacing: 12) {
            Button {
                guard !m.route.isAutomatic else { return }
                store.setRoute(model.hasRoute(m, .tailscale) ? .automaticTailscaleFirst : .automaticLocalFirst, for: m)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.triangle.branch").frame(width: 26).foregroundStyle(LibraryStyle.accent)
                    Text("Automatic").foregroundStyle(.primary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            Menu {
                Button { store.setRoute(.automaticTailscaleFirst, for: m) } label: {
                    Label("Tailscale first", systemImage: m.route == .automaticTailscaleFirst ? "checkmark" : Route.tailscale.icon)
                }
                Button { store.setRoute(.automaticLocalFirst, for: m) } label: {
                    Label("Local first", systemImage: m.route == .automaticLocalFirst ? "checkmark" : Route.local.icon)
                }
            } label: {
                HStack(spacing: 4) {
                    Text(m.route == .automaticLocalFirst ? "Local first" : "Tailscale first")
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .accessibilityLabel("Order")
            check(m.route.isAutomatic)
        }
        .listRowBackground(Rectangle().fill(.ultraThinMaterial))
    }

    private func routeRow(_ r: Route) -> some View {
        let pref: RoutePreference = r == .tailscale ? .tailscale : .local
        return Button {
            if model.hasRoute(m, r) { store.setRoute(pref, for: m) } else { editing = true }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: r.icon).frame(width: 26).foregroundStyle(LibraryStyle.accent)
                Text(r.label).foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(detail(r))
                    .font(.caption.monospaced())
                    .foregroundStyle(model.hasRoute(m, r) ? Color.secondary : LibraryStyle.accent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                check(m.route == pref)
            }
            .contentShape(Rectangle())
        }
        .listRowBackground(Rectangle().fill(.ultraThinMaterial))
        .accessibilityLabel("\(r.label), \(detail(r))")
    }

    private func check(_ on: Bool) -> some View {
        Image(systemName: "checkmark")
            .font(.body.weight(.semibold))
            .foregroundStyle(LibraryStyle.accent)
            .opacity(on ? 1 : 0)
            .accessibilityHidden(!on)
            .accessibilityLabel("Selected")
    }

    private func detail(_ r: Route) -> String {
        if let a = m.address(for: r) { return a }
        if r == .local, m.bonjourName != nil { return online ? "Bonjour · here" : "Bonjour · not seen now" }
        return "Add…"
    }

    private var footer: String {
        let order = m.route.isAutomatic ? m.route.order : [Route.tailscale, .local]
        return "Automatic tries \(order[0].label) first and uses \(order[1].label) if it doesn't answer. Pairing and encryption are the same on every route."
    }

    private func open(_ way: ViewerModel.WayIn) {
        let machine = m
        dismiss()
        // Let the sheet go down before the screen changes to "Connecting…".
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.connect(machine: machine, way: way) }
    }
}

// MARK: - Edit or add

/// Name, look and both addresses of a computer. Also used to add one by address.
struct MachineEditView: View {
    @ObservedObject var model: ViewerModel
    @ObservedObject var browser: HostBrowser
    @ObservedObject var store: MachineStore
    let isNew: Bool
    @State private var draft: Machine
    @Environment(\.dismiss) private var dismiss

    init(model: ViewerModel, browser: HostBrowser, store: MachineStore, machine: Machine, isNew: Bool) {
        self.model = model
        self.browser = browser
        self.store = store
        self.isNew = isNew
        _draft = State(initialValue: machine)
    }

    var body: some View {
        Form {
            Section("Name") {
                TextField(isNew ? "For example, Mac Studio" : "Name", text: $draft.name)
                Picker("Looks like", selection: $draft.style) {
                    ForEach(DeviceStyle.allCases) { s in
                        Label(s.label, systemImage: s == .auto ? "wand.and.stars" : s.symbol).tag(s)
                    }
                }
            }

            Section {
                addressField("MagicDNS name or 100.x address", \.tailscaleAddress)
            } header: {
                Label("Tailscale", systemImage: Route.tailscale.icon)
            } footer: {
                Text("Works away from home when both devices are on your tailnet. Port 47700 unless you add :port.")
            }

            Section {
                addressField("host.local or 192.168.x.x (optional)", \.localAddress)
                Picker("Found with Bonjour", selection: $draft.bonjourName) {
                    Text("None").tag(String?.none)
                    ForEach(bonjourChoices, id: \.self) { n in Text(n).tag(String?.some(n)) }
                }
            } header: {
                Label("Local network", systemImage: Route.local.icon)
            } footer: {
                Text("Leave the address empty to find the computer with Bonjour while it's on this Wi-Fi.")
            }

            if !isNew {
                Section("Route") {
                    Picker("Route", selection: $draft.route) {
                        ForEach(RoutePreference.allCases) { r in
                            Text(r.isAutomatic ? "Automatic · \(r.label)" : r.label).tag(r)
                        }
                    }
                }
            }

            if let problem {
                Section { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            }
        }
        .navigationTitle(isNew ? "Add a computer" : "Edit")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if isNew { Button("Cancel") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save).disabled(problem != nil || !hasAnyAddress)
            }
        }
    }

    private var bonjourChoices: [String] {
        var names = browser.discovered.map(\.name)
        if let b = draft.bonjourName, !names.contains(b) { names.insert(b, at: 0) }
        return names
    }

    private var hasAnyAddress: Bool {
        draft.address(for: .tailscale) != nil || draft.address(for: .local) != nil || draft.bonjourName != nil
    }

    /// Spaces or an address that can't be read.
    private var problem: String? {
        for (label, a) in [("Tailscale", draft.tailscaleAddress), ("Local", draft.localAddress)] {
            guard let a = a?.trimmingCharacters(in: .whitespaces), !a.isEmpty else { continue }
            if a.contains(" ") || AddressParser.endpoint(a) == nil { return "The \(label) address can't be read. Use a name, an IP, or name:port." }
        }
        return nil
    }

    private func addressField(_ prompt: String, _ kp: WritableKeyPath<Machine, String?>) -> some View {
        TextField(prompt, text: Binding(get: { draft[keyPath: kp] ?? "" },
                                        set: { draft[keyPath: kp] = $0.isEmpty ? nil : $0 }))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
            .font(.body.monospaced())
    }

    private func save() {
        var m = draft
        m.tailscaleAddress = m.tailscaleAddress?.trimmingCharacters(in: .whitespacesAndNewlines)
        m.localAddress = m.localAddress?.trimmingCharacters(in: .whitespacesAndNewlines)
        if isNew {
            m.route = m.address(for: .tailscale) != nil ? .automaticTailscaleFirst : .automaticLocalFirst
        }
        store.save(m)
        dismiss()
    }
}
