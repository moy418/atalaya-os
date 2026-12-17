import XCTest
import CryptoKit
@testable import AtalayaKit

/// Handshake y cifrado (docs/seguridad.md, "Cifrado").
final class CryptoTests: XCTestCase {
    func testTranscriptLayout() {
        let t = Handshake.transcript(clientEphemeral: Data(repeating: 1, count: 32), serverEphemeral: Data(repeating: 2, count: 32),
                                     clientIdentity: Data(repeating: 3, count: 32), serverIdentity: Data(repeating: 4, count: 32))
        var expected = Data("atalaya-handshake-v1".utf8)
        for b: UInt8 in [1, 2, 3, 4] { expected.append(Data(repeating: b, count: 32)) }
        XCTAssertEqual(t, expected)
    }

    private func pair(code clientCode: String?, _ serverCode: String?) throws -> (SecureChannel, SecureChannel) {
        let c = Curve25519.KeyAgreement.PrivateKey(), s = Curve25519.KeyAgreement.PrivateKey()
        let t = Data("transcript".utf8)
        let client = try Handshake.channel(ephemeral: c, peerEphemeral: s.publicKey.rawRepresentation, transcript: t,
                                           code: clientCode, isServer: false)
        let server = try Handshake.channel(ephemeral: s, peerEphemeral: c.publicKey.rawRepresentation, transcript: t,
                                           code: serverCode, isServer: true)
        return (client, server)
    }

    func testBothDirectionsOpenInOrder() throws {
        let (client, server) = try pair(code: nil, nil)
        for i in 0..<3 {
            let msg = Data("hola \(i)".utf8)
            XCTAssertEqual(try server.open(type: 20, client.seal(type: 20, msg)), msg)
            XCTAssertEqual(try client.open(type: 5, server.seal(type: 5, msg)), msg)
        }
    }

    func testTypeIsAuthenticated() throws {
        let (client, server) = try pair(code: nil, nil)
        let sealed = try client.seal(type: 20, Data("x".utf8))
        XCTAssertThrowsError(try server.open(type: 21, sealed))
    }

    func testWrongPairingCodeGivesDifferentKeys() throws {
        let (client, server) = try pair(code: "123456", "654321")
        XCTAssertThrowsError(try server.open(type: 3, client.seal(type: 3, Data("auth".utf8))))
    }

    func testSkippingAMessageDesyncsTheCounter() throws {
        let (client, server) = try pair(code: nil, nil)
        _ = try client.seal(type: 20, Data("perdido".utf8))
        XCTAssertThrowsError(try server.open(type: 20, client.seal(type: 20, Data("siguiente".utf8))),
                             "por eso un tipo desconocido se descifra igual antes de ignorarlo")
    }

    func testSignatureOverTranscript() throws {
        let key = Curve25519.Signing.PrivateKey()
        let t = Data("t".utf8)
        let sig = try key.signature(for: t)
        XCTAssertTrue(Identity.verify(signature: sig, data: t, publicKey: key.publicKey.rawRepresentation))
        XCTAssertFalse(Identity.verify(signature: sig, data: Data("otro".utf8), publicKey: key.publicKey.rawRepresentation))
    }
}
