import SwiftUI
import AtalayaKit

/// Home of the viewer: Library (saved computers and those on this network), Nearby (Bonjour) and Sessions.
struct ConnectionsView: View {
    @ObservedObject var model: ViewerModel
    @ObservedObject var browser: HostBrowser
    @ObservedObject var store: MachineStore
    /// Computer asked for by link (`atalayaos://open?host=linux|windows|mac|<name>`): opens as soon as it shows up.
    @Binding var target: String?

    enum Tab: Hashable { case library, nearby, sessions }

    @State private var tab: Tab = .library
    @State private var selected: Machine?
    @State private var editing: Machine?
    @State private var showAdd = false
    @State private var showSettings = false
    @State private var showDemo = false
    @State private var searchedLongEnough = false

    var body: some View {
        TabView(selection: $tab) {
            LibraryTab(model: model, browser: browser, store: store, actions: actions,
                       showAdd: $showAdd, showSettings: $showSettings, showDemo: $showDemo)
                .tabItem { Label("Library", systemImage: "square.grid.2x2.fill") }
                .tag(Tab.library)
            NearbyTab(model: model, browser: browser, store: store, actions: actions, searchedLongEnough: searchedLongEnough)
                .tabItem { Label("Nearby", systemImage: "dot.radiowaves.left.and.right") }
                .tag(Tab.nearby)
            SessionsTab(model: model, browser: browser, store: store, actions: actions)
                .tabItem { Label("Sessions", systemImage: "clock.arrow.circlepath") }
                .tag(Tab.sessions)
        }
        .tint(LibraryStyle.accent)
        .sheet(item: $selected) { m in
            MachineSheet(model: model, browser: browser, store: store, initial: m)
        }
        .sheet(item: $editing) { m in
            NavigationStack { MachineEditView(model: model, browser: browser, store: store, machine: m, isNew: false) }
        }
        .sheet(isPresented: $showAdd) {
            NavigationStack { MachineEditView(model: model, browser: browser, store: store, machine: .new(), isNew: true) }
        }
        .sheet(isPresented: $showSettings) {
            LibrarySettingsView(onDemo: {
                showSettings = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showDemo = true }
            })
        }
        .fullScreenCover(isPresented: $showDemo) { DemoScreen { showDemo = false } }
        .onAppear {
            browser.start()
            // Screenshots and App Review: launch with -AtalayaDemo to open the demo directly.
            if ProcessInfo.processInfo.arguments.contains("-AtalayaDemo") { showDemo = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { searchedLongEnough = true }
        }
        .onChange(of: autoKey, initial: true) { openTarget() }
    }

    private var actions: MachineActions {
        MachineActions(
            select: { selected = $0 },
            open: { m, way in model.connect(machine: m, way: way) },
            setRoute: { m, r in store.setRoute(r, for: m) },
            edit: { editing = $0 },
            remove: { store.remove($0) },
            deck: ViewerHooks.openDeck == nil ? nil : { m in ViewerHooks.openDeck?(Self.deckProfile(m.kind)) }
        )
    }

    static func deckProfile(_ kind: HostKind) -> String {
        switch kind { case .linux: "linux"; case .windows: "windows"; case .mac: "mac" }
    }

    // MARK: link (atalayaos://open?host=…)

    private var autoKey: String { target.map { "\($0)|\(browser.discovered.map(\.name).joined(separator: ","))" } ?? "" }

    private func openTarget() {
        guard let t = target?.lowercased() else { return }
        let all = store.library(discovered: browser.discovered)
        let online = Set(browser.discovered.map(\.name))
        // Computers on this network first, like the list did before the Library.
        let ordered = all.filter { online.contains($0.bonjourName ?? "") } + all.filter { !online.contains($0.bonjourName ?? "") }
        let match = ordered.first { m in
            let n = (m.bonjourName ?? m.name).lowercased()
            switch t {
            case "linux": return m.kind == .linux
            case "windows": return m.kind == .windows
            case "mac": return m.kind == .mac
            case "pc": return m.kind != .mac
            default: return n == t || n.hasPrefix(t) || m.name.lowercased().hasPrefix(t)
            }
        }
        if let match { target = nil; model.connect(machine: match) }
        else if searchedLongEnough { target = nil }
    }
}

/// What a card or row can do with its computer.
struct MachineActions {
    var select: (Machine) -> Void
    var open: (Machine, ViewerModel.WayIn) -> Void
    var setRoute: (Machine, RoutePreference) -> Void
    var edit: (Machine) -> Void
    var remove: (Machine) -> Void
    var deck: ((Machine) -> Void)?
}

// MARK: - Library

private struct LibraryTab: View {
    @ObservedObject var model: ViewerModel
    @ObservedObject var browser: HostBrowser
    @ObservedObject var store: MachineStore
    let actions: MachineActions
    @Binding var showAdd: Bool
    @Binding var showSettings: Bool
    @Binding var showDemo: Bool
    @State private var query = ""
    @AppStorage("library.layout") private var layout = "grid"
    @Environment(\.horizontalSizeClass) private var hsc

    private var machines: [Machine] {
        let all = store.library(discovered: browser.discovered)
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter { m in
            [m.name, m.bonjourName, m.tailscaleAddress, m.localAddress].compactMap { $0?.lowercased() }.contains { $0.contains(q) }
        }
    }

    private var lastSession: Machine? {
        store.recents.lazy.compactMap { store.machine(id: $0.machineID) }.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if machines.isEmpty {
                        if query.isEmpty { emptyState } else {
                            ContentUnavailableView.search(text: query).frame(maxWidth: .infinity)
                        }
                    } else if layout == "grid" {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: hsc == .regular ? 200 : 150), spacing: 14)], spacing: 14) {
                            ForEach(machines) { m in card(m) }
                        }
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(machines) { m in row(m) }
                        }
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity)
            }
            .background(LibraryBackground())
            .navigationTitle("Library")
            .searchable(text: $query, prompt: "Search computers")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if let open = ViewerHooks.openDeck {
                        Button { open(nil) } label: { Image(systemName: "square.grid.3x3.square") }
                            .accessibilityLabel("Open the Deck")
                    }
                    Button {
                        if let m = lastSession { actions.open(m, .screen) }
                    } label: { Image(systemName: "bolt.fill") }
                        .disabled(lastSession == nil)
                        .accessibilityLabel(lastSession.map { "Reconnect to \($0.name)" } ?? "Reconnect")
                    Button { layout = layout == "grid" ? "list" : "grid" } label: {
                        Image(systemName: layout == "grid" ? "list.bullet" : "square.grid.2x2")
                    }
                    .accessibilityLabel(layout == "grid" ? "Show as list" : "Show as grid")
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add a computer")
                }
            }
        }
    }

    private func online(_ m: Machine) -> Bool { browser.discovered.contains { $0.name == m.bonjourName } }
    private func reachable(_ m: Machine) -> Bool { m.route.order.contains { model.hasRoute(m, $0) } }

    private func card(_ m: Machine) -> some View {
        MachineCard(machine: m, online: online(m), saved: store.isSaved(m), reachable: reachable(m),
                    availableRoutes: Route.allCases.filter { model.hasRoute(m, $0) }, actions: actions)
    }

    private func row(_ m: Machine) -> some View {
        MachineRow(machine: m, online: online(m), saved: store.isSaved(m), reachable: reachable(m),
                   availableRoutes: Route.allCases.filter { model.hasRoute(m, $0) }, actions: actions)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Set up a computer", systemImage: "desktopcomputer").font(.title3.weight(.bold))
            Text("1. Install the Atalaya host on your Mac, Linux or Windows computer and open it.")
            Text("2. Keep this device on the same Wi-Fi. The computer shows up here by itself.")
            Text("3. Tap it and type the 6-digit code the computer shows.")
            Text("Away from home? Install Tailscale on both and add the computer with + by its Tailscale name.")
                .font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button { showAdd = true } label: { Label("Add by address", systemImage: "plus") }
                    .buttonStyle(.borderedProminent)
                Button { showDemo = true } label: { Label("Try the demo", systemImage: "sparkles.tv") }
                    .buttonStyle(.bordered)
            }
            .padding(.top, 4)
        }
        .font(.subheadline)
        .padding(20)
        .frame(maxWidth: 620, alignment: .leading)
        .glassCard()
    }
}

// MARK: - Card and row

/// The "…" menu of a computer: open it, pick a route, edit or remove it.
struct MachineMenu: View {
    let machine: Machine
    let saved: Bool
    let availableRoutes: [Route]
    let actions: MachineActions

    var body: some View {
        Menu {
            Button { actions.open(machine, .screen) } label: { Label("Screen", systemImage: "play.display") }
            Button { actions.open(machine, .agent) } label: { Label("Screen and agent", systemImage: "sparkles") }
            if let deck = actions.deck {
                Button { deck(machine) } label: { Label("Deck", systemImage: "square.grid.3x3.square") }
            }
            Menu {
                ForEach(RoutePreference.allCases) { r in
                    Button {
                        actions.setRoute(machine, r)
                    } label: {
                        Label(r.isAutomatic ? "Automatic · \(r.label)" : r.label,
                              systemImage: machine.route == r ? "checkmark" : r.icon)
                    }
                    .disabled(!r.isAutomatic && !availableRoutes.contains(r.order[0]))
                }
            } label: { Label("Route", systemImage: "arrow.triangle.branch") }
            Divider()
            Button { actions.edit(machine) } label: { Label("Edit", systemImage: "pencil") }
            if saved {
                Button(role: .destructive) { actions.remove(machine) } label: { Label("Remove from Library", systemImage: "trash") }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More for \(machine.name)")
    }
}

struct MachineCard: View {
    let machine: Machine
    let online: Bool
    let saved: Bool
    let reachable: Bool
    let availableRoutes: [Route]
    let actions: MachineActions

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Spacer(minLength: 0)
                MachineGlyph(machine: machine, size: 92)
                Spacer(minLength: 0)
            }
            .padding(.top, 6)
            HStack(alignment: .bottom, spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if online { Circle().fill(LibraryStyle.online).frame(width: 7, height: 7) }
                        Text(machine.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                    RouteLabel(machine: machine, available: reachable)
                }
                Spacer(minLength: 0)
                MachineMenu(machine: machine, saved: saved, availableRoutes: availableRoutes, actions: actions)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onTapGesture { actions.select(machine) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(machine.name), \(online ? "on this network, " : "")\(reachable ? machine.route.label : "no address")")
    }
}

struct MachineRow: View {
    let machine: Machine
    let online: Bool
    let saved: Bool
    let reachable: Bool
    let availableRoutes: [Route]
    let actions: MachineActions

    var body: some View {
        HStack(spacing: 14) {
            MachineGlyph(machine: machine, size: 52, showsBadge: false)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if online { Circle().fill(LibraryStyle.online).frame(width: 7, height: 7) }
                    Text(machine.name).font(.body.weight(.semibold)).lineLimit(1)
                }
                RouteLabel(machine: machine, available: reachable)
            }
            Spacer(minLength: 0)
            MachineMenu(machine: machine, saved: saved, availableRoutes: availableRoutes, actions: actions)
        }
        .padding(12)
        .glassCard(radius: 18)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture { actions.select(machine) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(machine.name), \(online ? "on this network, " : "")\(reachable ? machine.route.label : "no address")")
    }
}

// MARK: - Nearby

private struct NearbyTab: View {
    @ObservedObject var model: ViewerModel
    @ObservedObject var browser: HostBrowser
    @ObservedObject var store: MachineStore
    let actions: MachineActions
    let searchedLongEnough: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if browser.discovered.isEmpty {
                        HStack(spacing: 12) {
                            if searchedLongEnough {
                                Image(systemName: "antenna.radiowaves.left.and.right.slash").foregroundStyle(.secondary)
                                Text("No computers found on this network yet.")
                            } else {
                                ProgressView()
                                Text("Looking for computers…")
                            }
                        }
                        .foregroundStyle(.secondary)
                    }
                    ForEach(browser.discovered) { h in
                        let m = store.machine(forBonjour: h.name) ?? .discovered(h.name)
                        Button { actions.select(m) } label: {
                            HStack(spacing: 14) {
                                MachineGlyph(machine: m, size: 46, showsBadge: false)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(m.name).font(.body.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                                    Text("\(m.kind.label.capitalized) · on this network").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                if store.isSaved(m) {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(LibraryStyle.online)
                                        .accessibilityLabel("In Library")
                                } else {
                                    Text("New").font(.caption.weight(.bold)).foregroundStyle(LibraryStyle.accent)
                                        .padding(.horizontal, 8).padding(.vertical, 3)
                                        .background(LibraryStyle.accent.opacity(0.15), in: Capsule())
                                }
                            }
                        }
                        .listRowBackground(Rectangle().fill(.ultraThinMaterial))
                    }
                } header: {
                    Text("On this network")
                } footer: {
                    Text("Computers running the Atalaya host on this Wi-Fi show up here by themselves (Bonjour). Away from home, add a computer in Library with + by its Tailscale name.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(LibraryBackground())
            .navigationTitle("Nearby")
            .refreshable {
                browser.stop()
                browser.start()
            }
        }
    }
}

// MARK: - Sessions

private struct SessionsTab: View {
    @ObservedObject var model: ViewerModel
    @ObservedObject var browser: HostBrowser
    @ObservedObject var store: MachineStore
    let actions: MachineActions

    var body: some View {
        NavigationStack {
            Group {
                if store.recents.isEmpty {
                    ContentUnavailableView("No sessions yet", systemImage: "clock",
                                           description: Text("Computers you connect to show up here, with the route that was used."))
                } else {
                    List {
                        Section("Recent") {
                            ForEach(store.recents) { r in
                                let m = store.machine(id: r.machineID)
                                HStack(spacing: 14) {
                                    if let m {
                                        MachineGlyph(machine: m, size: 42, showsBadge: false)
                                    } else {
                                        Image(systemName: "desktopcomputer").font(.title2).frame(width: 42, height: 42)
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(m?.name ?? r.name).font(.body.weight(.semibold)).lineLimit(1)
                                        HStack(spacing: 4) {
                                            Image(systemName: r.route.icon)
                                            Text("\(r.route.label) · ")
                                            Text(r.date, format: .relative(presentation: .named))
                                        }
                                        .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    if let m {
                                        Button("Connect") { actions.open(m, .screen) }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                    } else {
                                        Text("Removed").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .listRowBackground(Rectangle().fill(.ultraThinMaterial))
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(LibraryBackground())
            .navigationTitle("Sessions")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear") { store.clearRecents() }.disabled(store.recents.isEmpty)
                }
            }
        }
    }
}

// MARK: - Settings

struct LibrarySettingsView: View {
    let onDemo: () -> Void
    @AppStorage(AppearanceSetting.storageKey) private var appearance = AppearanceSetting.system.rawValue
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(AppearanceSetting.allCases) { a in Text(a.label).tag(a.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                Section {
                    Button { onDemo() } label: { Label("Try the demo (no computer needed)", systemImage: "sparkles.tv") }
                }
                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
                } footer: {
                    Text("A session on a computer's screen always uses the dark look.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
