import XCTest
import CryptoKit
@testable import AtalayaKit

/// Llave de la casa. Los valores esperados se calcularon aparte con hmac/hashlib de Python, como `household.py`
/// de la PC: llave = bytes 0…31, efímera = 32×0x11, identidad = 32×0x22, segundos = 1764400000.
final class HouseholdTests: XCTestCase {
    private let keyText = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=\n"
    private let eph = Data(repeating: 0x11, count: 32)
    private let id = Data(repeating: 0x22, count: 32)

    private func key() throws -> SymmetricKey { try XCTUnwrap(Household.parseKey(keyText)) }

    func testParseKey() {
        XCTAssertNotNil(Household.parseKey(keyText))
        XCTAssertNil(Household.parseKey(""))
        XCTAssertNil(Household.parseKey("no es base64"))
        XCTAssertNil(Household.parseKey(Data(repeating: 1, count: 16).base64EncodedString()), "menos de 32 bytes")
    }

    func testHelloProofVector() throws {
        let proof = Household.helloProof(key: try key(), ephemeralKey: eph, identityKey: id)
        XCTAssertEqual(proof.map { String(format: "%02x", $0) }.joined(),
                       "3d8e779665ecb22c37ddf8e990aba4af75612ed6b35e87eca48d3b6d4fba3e47")
        XCTAssertTrue(Household.verifyHello(proof: proof, ephemeralKey: eph, identityKey: id, key: try key()))
    }

    func testHelloProofIsBoundToTheEphemeralKey() throws {
        let proof = Household.helloProof(key: try key(), ephemeralKey: eph, identityKey: id)
        XCTAssertFalse(Household.verifyHello(proof: proof, ephemeralKey: Data(repeating: 0x33, count: 32), identityKey: id,
                                             key: try key()), "una prueba robada no sirve para otra conexión")
        XCTAssertFalse(Household.verifyHello(proof: nil, ephemeralKey: eph, identityKey: id, key: try key()))
        XCTAssertFalse(Household.verifyHello(proof: proof.prefix(16), ephemeralKey: eph, identityKey: id, key: try key()))
    }

    func testDeckProofVector() throws {
        XCTAssertEqual(Household.deckProof(key: try key(), timestamp: 1_764_400_000),
                       "1764400000.D2GHjHLEwyLufBtkjkkq5nr8tVuKp8G6kiQWY/eQY6g=")
    }

    func testDeckProofWindow() throws {
        let k = try key()
        let header = Household.deckProof(key: k, timestamp: 1_764_400_000)
        XCTAssertTrue(Household.verifyDeckProof(header, key: k, now: 1_764_400_000))
        XCTAssertTrue(Household.verifyDeckProof(header, key: k, now: 1_764_400_120))
        XCTAssertFalse(Household.verifyDeckProof(header, key: k, now: 1_764_400_121))
        XCTAssertFalse(Household.verifyDeckProof(header, key: k, now: 1_764_399_879))
        XCTAssertFalse(Household.verifyDeckProof("1764400000.AAAA", key: k, now: 1_764_400_000))
        XCTAssertFalse(Household.verifyDeckProof("basura", key: k, now: 1_764_400_000))
    }
}
