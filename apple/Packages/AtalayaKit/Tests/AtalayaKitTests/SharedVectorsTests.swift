import XCTest
import CryptoKit
@testable import AtalayaKit

/// Vectores compartidos del protocolo v1 (Resources/protocolo-v1.json, generados en la PC con
/// tools/generar-vectores.py). La PC (Python) y la tele (Java) validan el mismo archivo. Llaves de PRUEBA.
/// Si una prueba falla, no "arregles" el archivo: avisa a la PC qué campo y qué valor da Swift.
final class SharedVectorsTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "protocolo-v1", withExtension: "json"))
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func obj(_ k: String) throws -> [String: Any] { try XCTUnwrap(v[k] as? [String: Any], k) }
    private func hex(_ s: Any?) throws -> Data {
        let str = try XCTUnwrap(s as? String)
        var d = Data(capacity: str.count / 2)
        var i = str.startIndex
        while i < str.endIndex {
            let j = str.index(i, offsetBy: 2)
            d.append(try XCTUnwrap(UInt8(str[i..<j], radix: 16)))
            i = j
        }
        return d
    }
    private func hexString(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }

    // MARK: Tipos y marco

    func testMessageTypes() throws {
        let tipos = try XCTUnwrap(v["tipos"] as? [String: Int])
        func camel(_ s: String) -> String {
            let parts = s.lowercased().split(separator: "_")
            return parts.first.map(String.init)! + parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        }
        var known = 0
        for (name, raw) in tipos {
            let t = MessageType(rawValue: UInt8(raw))
            XCTAssertNotNil(t, "\(name)=\(raw) no existe en Swift")
            if let t { XCTAssertEqual("\(t)".lowercased(), camel(name).lowercased(), "\(name)=\(raw)"); known += 1 }
        }
        XCTAssertEqual(known, tipos.count)
    }

    func testFrame() throws {
        let m = try obj("marco")
        let frame = FramedConnection.frame(UInt8(try XCTUnwrap(m["tipo"] as? Int)), try hex(m["carga_hex"]))
        XCTAssertEqual(hexString(frame), m["bytes_hex"] as? String)
    }

    // MARK: Saludo y llaves

    func testHandshake() throws {
        let s = try obj("saludo")
        let priv = try XCTUnwrap(s["privadas_de_prueba"] as? [String: String])
        let ev = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: try hex(priv["efimera_visor"]))
        let eh = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: try hex(priv["efimera_host"]))
        let iv = try Curve25519.Signing.PrivateKey(rawRepresentation: try hex(priv["identidad_visor"]))
        let ih = try Curve25519.Signing.PrivateKey(rawRepresentation: try hex(priv["identidad_host"]))

        XCTAssertEqual(hexString(ev.publicKey.rawRepresentation), s["efimera_visor_pub"] as? String)
        XCTAssertEqual(hexString(eh.publicKey.rawRepresentation), s["efimera_host_pub"] as? String)
        XCTAssertEqual(hexString(iv.publicKey.rawRepresentation), s["identidad_visor_pub"] as? String)
        XCTAssertEqual(hexString(ih.publicKey.rawRepresentation), s["identidad_host_pub"] as? String)

        let t = Handshake.transcript(clientEphemeral: ev.publicKey.rawRepresentation,
                                     serverEphemeral: eh.publicKey.rawRepresentation,
                                     clientIdentity: iv.publicKey.rawRepresentation,
                                     serverIdentity: ih.publicKey.rawRepresentation)
        XCTAssertEqual(hexString(t), s["transcript"] as? String)

        let shared = try ev.sharedSecretFromKeyAgreement(with: eh.publicKey)
        XCTAssertEqual(shared.withUnsafeBytes { hexString(Data($0)) }, s["secreto_x25519"] as? String)

        // CryptoKit firma Ed25519 con aleatoriedad: se verifica la firma del archivo, no se comparan bytes.
        let sig = try hex(s["firma_host_del_transcript"])
        XCTAssertTrue(Identity.verify(signature: sig, data: t, publicKey: ih.publicKey.rawRepresentation))
        XCTAssertTrue(Identity.verify(signature: try ih.signature(for: t), data: t, publicKey: ih.publicKey.rawRepresentation))

        // Llaves de sesión, recalculadas con la fórmula de docs/seguridad.md…
        func keys(_ code: String) -> (String, String) {
            var salt = t; salt.append(Data("|code:\(code)".utf8))
            let saltHash = Data(SHA256.hash(data: salt))
            func k(_ info: String) -> String {
                shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: saltHash, sharedInfo: Data(info.utf8),
                                               outputByteCount: 32).withUnsafeBytes { hexString(Data($0)) }
            }
            return (k("atalaya c2s"), k("atalaya s2c"))
        }
        let plain = keys("")
        XCTAssertEqual(plain.0, s["llave_c2s"] as? String)
        XCTAssertEqual(plain.1, s["llave_s2c"] as? String)
        let withCode = try XCTUnwrap(s["con_codigo_123456"] as? [String: String])
        let coded = keys("123456")
        XCTAssertEqual(coded.0, withCode["llave_c2s"])
        XCTAssertEqual(coded.1, withCode["llave_s2c"])

        // …y comprobadas contra el código real (Handshake.channel): lo que sella el visor con código lo abre un
        // canal hecho a mano con las llaves del archivo.
        let client = try Handshake.channel(ephemeral: ev, peerEphemeral: eh.publicKey.rawRepresentation, transcript: t,
                                           code: "123456", isServer: false)
        let server = SecureChannel(sendKey: SymmetricKey(data: try hex(withCode["llave_s2c"])),
                                   receiveKey: SymmetricKey(data: try hex(withCode["llave_c2s"])))
        XCTAssertEqual(try server.open(type: 3, client.seal(type: 3, Data("auth".utf8))), Data("auth".utf8))
    }

    // MARK: Cifrado

    func testSealedMessages() throws {
        let s = try obj("saludo")
        let priv = try XCTUnwrap(s["privadas_de_prueba"] as? [String: String])
        let ev = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: try hex(priv["efimera_visor"]))
        let eh = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: try hex(priv["efimera_host"]))
        let t = try hex(s["transcript"])
        // El canal del visor, por el camino real (sin código), sella con c2s y contador 0, 1, …
        let client = try Handshake.channel(ephemeral: ev, peerEphemeral: eh.publicKey.rawRepresentation, transcript: t,
                                           code: nil, isServer: false)
        let host = try Handshake.channel(ephemeral: eh, peerEphemeral: ev.publicKey.rawRepresentation, transcript: t,
                                         code: nil, isServer: true)
        let msgs = try XCTUnwrap((try obj("cifrado"))["mensajes"] as? [[String: Any]])
        for (i, m) in msgs.enumerated() {
            XCTAssertEqual(m["contador"] as? Int, i)
            let type = UInt8(try XCTUnwrap(m["tipo"] as? Int))
            let clear = Data(try XCTUnwrap(m["claro"] as? String).utf8)
            let sealed = try client.seal(type: type, clear)
            XCTAssertEqual(hexString(sealed), m["sellado_hex"] as? String, "mensaje \(i)")
            XCTAssertEqual(try host.open(type: type, try hex(m["sellado_hex"])), clear)
        }
    }

    // MARK: JSON

    func testHelloJSON() throws {
        let raw = try JSONSerialization.data(withJSONObject: try obj("hello_json"))
        let h = try Wire.decode(Hello.self, raw)
        let s = try obj("saludo")
        XCTAssertEqual(hexString(h.ephemeralKey), s["efimera_visor_pub"] as? String)
        XCTAssertEqual(hexString(h.identityKey), s["identidad_visor_pub"] as? String)
        XCTAssertEqual(h.audioCodecs, ["opus"])
        // Lo que Swift vuelve a codificar es el mismo objeto (el orden de las llaves no importa).
        let back = try XCTUnwrap(JSONSerialization.jsonObject(with: Wire.encode(h)) as? NSDictionary)
        XCTAssertEqual(back, try obj("hello_json") as NSDictionary)
        // La prueba de la llave de la casa del HELLO corresponde a sus llaves públicas.
        let casa = try obj("llave_de_la_casa")
        let key = SymmetricKey(data: try hex(casa["llave_hex"]))
        XCTAssertTrue(Household.verifyHello(proof: h.householdProof, ephemeralKey: h.ephemeralKey,
                                            identityKey: h.identityKey, key: key),
                      "householdProof del HELLO: Swift da \(Household.helloProof(key: key, ephemeralKey: h.ephemeralKey, identityKey: h.identityKey).base64EncodedString())")
    }

    func testInputJSON() throws {
        let inputs = try obj("input_json")
        let swift: [String: InputEvent] = [
            "pointerMove": .pointerMove(x: 0.5, y: 0.25),
            "pointerButton": .pointerButton(x: 0.5, y: 0.25, button: .left, down: true, clickCount: 2),
            "scroll": .scroll(x: 0.5, y: 0.5, dx: 0, dy: -3),
            "key": .key(code: 0, down: true, modifiers: [.command]),
            "text": .text("¡hola ñ!"),
        ]
        XCTAssertEqual(Set(inputs.keys), Set(swift.keys))
        for (name, event) in swift {
            let mine = try XCTUnwrap(JSONSerialization.jsonObject(with: Wire.encode(event)) as? NSDictionary)
            XCTAssertEqual(mine, try XCTUnwrap(inputs[name] as? NSDictionary), name)
            let theirs = try JSONSerialization.data(withJSONObject: try XCTUnwrap(inputs[name]))
            XCTAssertNoThrow(try Wire.decode(InputEvent.self, theirs), name)
        }
    }

    func testSystemActions() throws {
        XCTAssertEqual(Set(try XCTUnwrap(v["system_actions"] as? [String])),
                       ["closeWindow", "nextWorkspace", "prevWorkspace", "fullscreen", "launcher", "minimize"])
    }

    // MARK: Paquetes

    func testVideoPacket() throws {
        let m = try obj("video_packet")
        let sets = try XCTUnwrap(m["parametros_hex"] as? [String]).map { try hex($0) }
        let p = VideoPacket(isKeyframe: try XCTUnwrap(m["keyframe"] as? Bool),
                            ptsMicros: UInt64(try XCTUnwrap(m["pts_micros"] as? Int)),
                            parameterSets: sets, sampleData: try hex(m["muestra_hex"]))
        XCTAssertEqual(hexString(p.encoded()), m["bytes_hex"] as? String)
        let back = try VideoPacket(decoding: try hex(m["bytes_hex"]))
        XCTAssertEqual(back.parameterSets, sets)
    }

    func testAudioPacket() throws {
        let m = try obj("audio_packet")
        let p = AudioPacket(flags: UInt8(try XCTUnwrap(m["flags"] as? Int)), seq: UInt32(try XCTUnwrap(m["seq"] as? Int)),
                            ptsMicros: UInt64(try XCTUnwrap(m["pts_micros"] as? Int)), payload: try hex(m["opus_hex"]))
        XCTAssertEqual(hexString(p.encoded()), m["bytes_hex"] as? String)
    }

    // MARK: Llave de la casa

    func testHousehold() throws {
        let m = try obj("llave_de_la_casa")
        let key = SymmetricKey(data: try hex(m["llave_hex"]))
        let proof = Household.helloProof(key: key, ephemeralKey: try hex(m["efimera_hex"]), identityKey: try hex(m["identidad_hex"]))
        XCTAssertEqual(hexString(proof), m["prueba_hello_hex"] as? String)
        XCTAssertEqual(Household.deckProof(key: key, timestamp: try XCTUnwrap(m["deck_ts"] as? Int)), m["deck_header"] as? String)
    }
}
