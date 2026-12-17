import Foundation
import CryptoKit

/// Optional shared key ("household key"): 32 secret bytes shared by one owner's own apps and computers, so
/// they skip the pairing code. Off unless the owner creates a key file; the public apps never ship one.
/// Con una prueba válida, un aparato entra sin código (HELLO) y el Deck entrega su token (/api/autopair).
/// Same contract as host-pc: docs/protocol.md.
public enum Household {
    public static let helloLabel = "atalaya-household-v1"
    public static let deckLabel = "atalaya-deck-v1"
    /// Ventana de validez de la prueba del Deck, en segundos (±).
    public static let deckWindow = 120

    /// El archivo guarda la llave en base64 (≥ 32 bytes). nil si está vacío o no es válido.
    public static func parseKey(_ text: String) -> SymmetricKey? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = Data(base64Encoded: trimmed), data.count >= 32 else { return nil }
        return SymmetricKey(data: data)
    }

    public static func loadKey(at url: URL) -> SymmetricKey? {
        (try? String(contentsOf: url, encoding: .utf8)).flatMap(parseKey)
    }

    /// HMAC-SHA256(llave, "atalaya-household-v1" + efímera + identidad), llaves públicas en bytes crudos.
    public static func helloProof(key: SymmetricKey, ephemeralKey: Data, identityKey: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: helloMessage(ephemeralKey, identityKey), using: key))
    }

    /// Comparación en tiempo constante.
    public static func verifyHello(proof: Data?, ephemeralKey: Data, identityKey: Data, key: SymmetricKey) -> Bool {
        guard let proof, proof.count == SHA256.byteCount else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: helloMessage(ephemeralKey, identityKey),
                                                      using: key)
    }

    /// Encabezado X-Atalaya-Proof: "<segundos unix>.<base64(HMAC(llave, "atalaya-deck-v1" + segundos))>".
    public static func deckProof(key: SymmetricKey, timestamp: Int) -> String {
        let ts = String(timestamp)
        let mac = HMAC<SHA256>.authenticationCode(for: Data((deckLabel + ts).utf8), using: key)
        return ts + "." + Data(mac).base64EncodedString()
    }

    public static func verifyDeckProof(_ header: String, key: SymmetricKey, now: Int) -> Bool {
        let parts = header.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2, let ts = Int(parts[0]), abs(now - ts) <= deckWindow,
              let mac = Data(base64Encoded: parts[1]) else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: Data((deckLabel + parts[0]).utf8), using: key)
    }

    private static func helloMessage(_ ephemeralKey: Data, _ identityKey: Data) -> Data {
        var msg = Data(helloLabel.utf8)
        msg.append(ephemeralKey)
        msg.append(identityKey)
        return msg
    }
}
