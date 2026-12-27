import SwiftUI

@main
struct AtalayaViewerApp: App {
    @StateObject private var model = ViewerModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var wasStreaming = false

    var body: some Scene {
        WindowGroup {
            // Dark while connected; the Library follows Settings > Appearance (ContentView sets it).
            ContentView(model: model)
                // atalayaos://open?host=linux|windows|mac|<name>: opens that computer as soon as it shows up.
                .onOpenURL { url in
                    guard url.scheme == "atalayaos",
                          let h = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                            .queryItems?.first(where: { $0.name == "host" })?.value, !h.isEmpty else { return }
                    model.open(target: h)
                }
        }
        .onChange(of: scenePhase) { _, newPhase in
            // iOS suspends sockets in the background; drop the session and pick it up again on return.
            switch newPhase {
            case .background:
                if case .streaming = model.phase { wasStreaming = true }
                model.disconnect()
            case .active:
                if wasStreaming { wasStreaming = false; model.reconnect() }
            default:
                break
            }
        }
    }
}
