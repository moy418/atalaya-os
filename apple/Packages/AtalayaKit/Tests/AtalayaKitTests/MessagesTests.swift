import XCTest
@testable import AtalayaKit

/// Formas JSON y binarias del protocolo común (docs/protocolo.md). Si una falla, se rompió el contrato con la PC.
final class MessagesTests: XCTestCase {
    private func json(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testMessageTypeNumbers() {
        let expected: [MessageType: UInt8] = [
            .hello: 1, .helloAck: 2, .auth: 3, .sessionConfig: 5, .authFailed: 6, .video: 10, .audio: 11,
            .requestKeyframe: 12, .audioControl: 13, .input: 20, .screenSize: 22, .textFocus: 23,
            .displayScale: 24, .systemAction: 25, .clipboard: 30, .clipboardRequest: 31, .appListRequest: 32,
            .appList: 33, .focusApp: 34, .menuRequest: 35, .menuBar: 36, .menuPick: 37, .frontApp: 38, .lockState: 39,
            .ping: 50, .pong: 51, .installedAppsRequest: 60, .installedApps: 61, .launchApp: 62,
        ]
        for (type, raw) in expected { XCTAssertEqual(type.rawValue, raw, "\(type)") }
        for (type, _) in expected {
            XCTAssertEqual(type.isPlaintext, [.hello, .helloAck, .authFailed].contains(type), "\(type) en claro")
        }
    }

    /// LOCK_STATE=39 del host Linux: `{"locked": true}` (atalaya_host/protocol.py encode_lock_state).
    func testLockStateDecodesHostPayload() throws {
        XCTAssertTrue(try Wire.decode(LockState.self, Data(#"{"locked": true}"#.utf8)).locked)
        XCTAssertFalse(try Wire.decode(LockState.self, Data(#"{"locked":false}"#.utf8)).locked)
    }

    func testHelloOptionalFieldsAreOmittedWhenNil() throws {
        let h = Hello(deviceName: "iPad", ephemeralKey: Data(repeating: 1, count: 32), identityKey: Data(repeating: 2, count: 32),
                      screenPixelWidth: 2360, screenPixelHeight: 1640, maxFPS: 60, codecs: [.h264])
        let o = try json(Wire.encode(h))
        XCTAssertEqual(o["version"] as? Int, 1)
        XCTAssertEqual(o["ephemeralKey"] as? String, Data(repeating: 1, count: 32).base64EncodedString())
        for k in ["density", "deviceKind", "audioCodecs", "householdProof"] { XCTAssertNil(o[k], k) }
    }

    func testHelloWithNewFieldsRoundTrips() throws {
        let h = Hello(deviceName: "iPad", ephemeralKey: Data(count: 32), identityKey: Data(count: 32), screenPixelWidth: 1,
                      screenPixelHeight: 1, maxFPS: 60, codecs: [.h264, .hevc], density: 2, deviceKind: "tablet",
                      audioCodecs: ["opus"], householdProof: Data(repeating: 9, count: 32))
        let o = try json(Wire.encode(h))
        XCTAssertEqual(o["audioCodecs"] as? [String], ["opus"])
        XCTAssertEqual(o["deviceKind"] as? String, "tablet")
        let back = try Wire.decode(Hello.self, Wire.encode(h))
        XCTAssertEqual(back.householdProof, h.householdProof)
        XCTAssertEqual(back.codecs, [.h264, .hevc])
    }

    func testOldHostHelloWithoutNewFieldsDecodes() throws {
        let old = #"{"version":1,"deviceName":"x","ephemeralKey":"","identityKey":"","screenPixelWidth":1,"screenPixelHeight":1,"maxFPS":30,"codecs":["h264"]}"#
        let h = try Wire.decode(Hello.self, Data(old.utf8))
        XCTAssertNil(h.audioCodecs)
        XCTAssertNil(h.householdProof)
    }

    func testInputEventShapes() throws {
        XCTAssertEqual(String(decoding: Wire.encode(InputEvent.text("¡hola!")), as: UTF8.self), #"{"text":{"_0":"¡hola!"}}"#)
        let move = try json(Wire.encode(InputEvent.pointerMove(x: 0.5, y: 0.25)))
        let inner = try XCTUnwrap(move["pointerMove"] as? [String: Double])
        XCTAssertEqual(inner, ["x": 0.5, "y": 0.25])
        let key = try json(Wire.encode(InputEvent.key(code: 0, down: true, modifiers: [.shift, .command])))
        XCTAssertEqual((key["key"] as? [String: Any])?["modifiers"] as? Int, 9)
        let tap = try json(Wire.encode(InputEvent.tap(x: 0, y: 1, button: .right, clickCount: 2)))
        XCTAssertEqual((tap["tap"] as? [String: Any])?["button"] as? String, "right")
    }

    func testModifierBits() {
        XCTAssertEqual(KeyModifiers.shift.rawValue, 1)
        XCTAssertEqual(KeyModifiers.control.rawValue, 2)
        XCTAssertEqual(KeyModifiers.option.rawValue, 4)
        XCTAssertEqual(KeyModifiers.command.rawValue, 8)
    }

    func testSessionConfigAudioFieldsOptional() throws {
        let c = try Wire.decode(SessionConfig.self, Data(#"{"pixelWidth":10,"pixelHeight":20,"fps":60,"codec":"h264"}"#.utf8))
        XCTAssertNil(c.audioCodec)
        let a = try Wire.decode(SessionConfig.self, Data(#"{"pixelWidth":10,"pixelHeight":20,"fps":60,"codec":"h264","audioCodec":"opus","audioSampleRate":48000,"audioChannels":2,"audioFrameMs":20,"workspace":true,"displayScale":1.75}"#.utf8))
        XCTAssertEqual(a.audioCodec, "opus")
        XCTAssertEqual(a.audioSampleRate, 48000)
        XCTAssertEqual(a.displayScale, 1.75)
    }

    func testSmallPayloads() throws {
        XCTAssertEqual(try json(Wire.encode(SystemAction(action: "closeWindow")))["action"] as? String, "closeWindow")
        XCTAssertEqual(try json(Wire.encode(AudioControl(enabled: false)))["enabled"] as? Bool, false)
        XCTAssertEqual(try json(Wire.encode(DisplayScale(scale: 1.5)))["scale"] as? Double, 1.5)
        XCTAssertNil(try json(Wire.encode(FocusApp(pid: 42)))["address"])
    }

    func testVideoPacketBytes() throws {
        let p = VideoPacket(isKeyframe: true, ptsMicros: 0x0102030405060708, parameterSets: [Data([0xAA, 0xBB])],
                            sampleData: Data([0, 0, 0, 1, 0x65]))
        let d = p.encoded()
        XCTAssertEqual([UInt8](d), [1, 1, 2, 3, 4, 5, 6, 7, 8, 1, 0, 2, 0xAA, 0xBB, 0, 0, 0, 1, 0x65])
        let back = try VideoPacket(decoding: d)
        XCTAssertTrue(back.isKeyframe)
        XCTAssertEqual(back.ptsMicros, p.ptsMicros)
        XCTAssertEqual(back.parameterSets, p.parameterSets)
        XCTAssertEqual(back.sampleData, p.sampleData)
    }

    func testAudioPacketHeaderIs13BytesBigEndian() throws {
        let p = AudioPacket(flags: 0, seq: 0x01020304, ptsMicros: 0x1112131415161718, payload: Data([0xF0, 0x0D]))
        let d = p.encoded()
        XCTAssertEqual([UInt8](d), [0, 1, 2, 3, 4, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0xF0, 0x0D])
        let back = try AudioPacket(decoding: d)
        XCTAssertEqual(back.seq, p.seq)
        XCTAssertEqual(back.ptsMicros, p.ptsMicros)
        XCTAssertEqual(back.payload, p.payload)
        XCTAssertThrowsError(try AudioPacket(decoding: Data([0, 1, 2])))
    }
}
