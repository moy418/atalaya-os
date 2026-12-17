import SwiftUI

/// Atalaya OS for Apple TV: find computers running the Atalaya host and see and control them with the remote.
@main
struct AtalayaTVApp: App {
    var body: some Scene {
        WindowGroup {
            EquiposView()
                .preferredColorScheme(.dark)
        }
    }
}
