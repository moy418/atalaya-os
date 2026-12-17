import SwiftUI
import AppKit

@main
struct AtalayaHostApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = HostController.shared.state

    var body: some Scene {
        MenuBarExtra {
            MenuView(state: state)
        } label: {
            if let code = state.pairingCode {
                Text(code)
            } else {
                Image(systemName: state.agent.controlling && !state.agent.paused ? "eye.circle.fill" : "eye.circle")
            }
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Only one host at a time: an older copy would hold the ports and the virtual display.
        let me = NSRunningApplication.current
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != me.processIdentifier }
        others.forEach { $0.terminate() }
        let delay: TimeInterval = others.isEmpty ? 0 : 1.5
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            HostController.shared.start()
        }
    }
}
