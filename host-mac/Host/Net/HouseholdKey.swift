import Foundation
import AtalayaKit

/// Optional shared key ("household key", off unless the file exists) on the Mac: `~/.config/atalaya/household.key` (o `$XDG_CONFIG_HOME/atalaya/`),
/// base64 de ≥ 32 bytes, permisos 600. Sin archivo, la verificación da false y se pide código como siempre.
/// La criptografía está en AtalayaKit (`Household`), compartida con el visor.
enum HouseholdKey {
    static func keyURL() -> URL {
        let base: URL
        if let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"], !xdg.isEmpty {
            base = URL(fileURLWithPath: xdg, isDirectory: true)
        } else {
            base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config", isDirectory: true)
        }
        return base.appendingPathComponent("atalaya/household.key", isDirectory: false)
    }

    static func verifyHello(proof: Data?, ephemeralKey: Data, identityKey: Data) -> Bool {
        guard let key = Household.loadKey(at: keyURL()) else { return false }
        return Household.verifyHello(proof: proof, ephemeralKey: ephemeralKey, identityKey: identityKey, key: key)
    }
}
