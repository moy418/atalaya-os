import AppKit
import ServiceManagement
import UserNotifications
import AtalayaKit

/// Emparejamiento: código de 6 dígitos (válido 10 min por aparato), aviso y ventana flotante.
extension HostController {
    // MARK: Pairing

    /// Keeps a pending 6-digit code valid for 10 minutes per viewer identity across reconnects.
    func codeFor(identityKey: Data) -> String {
        let now = Date()
        return pendingCodesLock.withLock {
            if let existing = pendingCodes[identityKey], existing.expiresAt > now {
                pendingCodes[identityKey] = (existing.code, now.addingTimeInterval(600))
                return existing.code
            }
            let code = Handshake.randomCode()
            pendingCodes[identityKey] = (code, now.addingTimeInterval(600))
            return code
        }
    }

    func showPairingCode(_ code: String, deviceName: String) {
        DispatchQueue.main.async {
            self.state.pairingCode = code
            self.state.pairingDevice = deviceName
            self.pairingWindow.show(code: code, deviceName: deviceName)
        }
        // Headless Macs: reachable over SSH with `cat ~/Library/Application\ Support/Atalaya/pairing-code.txt`.
        try? FileManager.default.createDirectory(at: pairingCodeFile.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? Data("\(code)\n".utf8).write(to: pairingCodeFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: pairingCodeFile.path)

        let content = UNMutableNotificationContent()
        content.title = "Pair \(deviceName)"
        content.body = "Enter \(code) on the device."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "pairing", content: content, trigger: nil))
    }

    func hidePairingCode(matching expectedCode: String? = nil) {
        if expectedCode == nil {
            pendingCodesLock.withLock { pendingCodes.removeAll() }
        }
        DispatchQueue.main.async {
            if let expectedCode, self.state.pairingCode != expectedCode {
                return
            }
            self.state.pairingCode = nil
            self.state.pairingDevice = nil
            self.pairingWindow.hide()
        }
        try? FileManager.default.removeItem(at: pairingCodeFile)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["pairing"])
    }
}
