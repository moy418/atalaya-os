import Foundation
import AtalayaKit

/// UI-facing state for the menu bar panel. Mutated on the main thread only.
final class AppState: ObservableObject {
    @Published var pairingCode: String?
    @Published var pairingDevice: String?
    @Published var viewerName: String?
    @Published var viewerMode: String?
    @Published var agent = AgentState()
    @Published var pairedDevices: [PairedDevice] = []
    @Published var pairingLocked = false
    @Published var screenRecordingOK = false
    @Published var accessibilityOK = false
    @Published var openAtLogin = false
    @Published var openAtLoginNeedsApproval = false
    @Published var openAtLoginError: String?
    @Published var trustTailnet = false
    @Published var autoFit = true
    @Published var agentOwnDisplay = true
    @Published var mirrorRealScreen = false
    @Published var mcpURL = ""
    @Published var mcpCommand = ""
    @Published var recentActions: [String] = []
}
