// Interop harness built from the real AtalayaKit sources (the same code the iPhone viewer and Mac host use).
//
//   AtalayaInterop viewer <host> <port> <seconds> <outdir>
//       Acts like ViewerConnection: hello -> helloAck check -> code from stdin if needed -> auth -> sessionConfig,
//       sends one InputEvent of every kind plus clipboard/ping/screenSize, decodes the video with VideoToolbox
//       (the iPhone's decoder family) and writes the first decoded frame to <outdir>/decoded.png.
//   AtalayaInterop host <port> <outdir>
//       Acts like HostSession on 127.0.0.1 (pairing code written to <outdir>/code.txt), sends sessionConfig,
//       agentState and a video packet, prints every InputEvent it decodes.
//
// Nothing is stored in the Keychain: identities are created in memory.
import Foundation
import Network
import CryptoKit
import VideoToolbox
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import AtalayaKit

setvbuf(stdout, nil, _IOLBF, 0)
func say(_ s: String) { print(s); fflush(stdout) }

// MARK: - Viewer

final class InteropViewer {
    let framed: FramedConnection
    let queue = DispatchQueue(label: "interop.viewer")
    let identity = Identity(privateKey: Curve25519.Signing.PrivateKey())
    let ephemeral = Curve25519.KeyAgreement.PrivateKey()
    let hello: Hello
    var ack: HelloAck?
    var transcript = Data()
    let seconds: Double
    let outDir: String
    var packets = 0, keyframes = 0, decodedFrames = 0, decodeErrors = 0
    var format: CMVideoFormatDescription?
    var session: VTDecompressionSession?
    var wrotePNG = false
    var firstVideo: Date?
    var pingSent = Date()

    init(host: String, port: UInt16, seconds: Double, outDir: String) {
        self.seconds = seconds
        self.outDir = outDir
        framed = FramedConnection(connection: NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!,
                                                           using: FramedConnection.tcpParameters()), queue: queue)
        hello = Hello(deviceName: "atalaya-host test client (Swift)", ephemeralKey: ephemeral.publicKey.rawRepresentation,
                      identityKey: identity.publicKey, screenPixelWidth: 2556, screenPixelHeight: 1179, maxFPS: 120,
                      codecs: [.h264, .hevc], density: 2)
    }

    func start() {
        framed.onReady = { [self] in framed.send(.hello, json: hello) }
        framed.onFrame = { [self] type, payload in handle(type, payload) }
        framed.onClose = { error in say("CLOSED \(String(describing: error))"); exit(error == nil ? 0 : 1) }
        framed.start()
    }

    func handle(_ type: MessageType, _ payload: Data) {
        do {
            switch type {
            case .helloAck:
                let a = try Wire.decode(HelloAck.self, payload)
                transcript = Handshake.transcript(clientEphemeral: hello.ephemeralKey, serverEphemeral: a.ephemeralKey,
                                                  clientIdentity: hello.identityKey, serverIdentity: a.identityKey)
                let ok = Identity.verify(signature: a.signature, data: transcript, publicKey: a.identityKey)
                say("HELLO_ACK host=\(a.hostName) id=\(a.hostID) fp=\(Identity.fingerprint(a.identityKey)) needsCode=\(a.needsCode) signatureValid=\(ok)")
                guard ok else { exit(3) }
                ack = a
                if a.needsCode {
                    say("NEEDS_CODE")
                    DispatchQueue.global().async { [self] in
                        let code = readLine()?.trimmingCharacters(in: .whitespaces) ?? ""
                        queue.async { try? self.finishAuth(code: code) }
                    }
                } else {
                    try finishAuth(code: nil)
                }
            case .authFailed:
                say("AUTH_FAILED \(String(data: payload, encoding: .utf8) ?? "")")
                exit(2)
            case .sessionConfig:
                let c = try Wire.decode(SessionConfig.self, payload)
                say("SESSION_CONFIG \(c.pixelWidth)x\(c.pixelHeight) fps=\(c.fps) codec=\(c.codec.rawValue)")
                framed.send(.requestKeyframe)
                sendTestMessages()
                queue.asyncAfter(deadline: .now() + seconds) { [self] in finish() }
            case .video:
                let p = try VideoPacket(decoding: payload)
                packets += 1
                if firstVideo == nil { firstVideo = Date() }
                if p.isKeyframe { keyframes += 1 }
                decode(p)
            case .pong:
                say("PONG rtt=\(String(format: "%.1f", Date().timeIntervalSince(pingSent) * 1000)) ms payload=\(payload.count) bytes")
            case .clipboard:
                say("CLIPBOARD \(try Wire.decode(ClipboardPayload.self, payload).text)")
            case .agentState:
                let s = try Wire.decode(AgentState.self, payload)
                say("AGENT_STATE controlling=\(s.controlling) paused=\(s.paused)")
            case .frontApp:
                let f = try Wire.decode(FrontApp.self, payload)
                say("FRONT_APP \(f.bundleID) \(f.name)")
            case .menuBar:
                let m = try Wire.decode(RemoteMenuBar.self, payload)
                say("MENU_BAR app=\(m.appName) menus=\(m.menus.count)")
            case .appList:
                let l = try Wire.decode(AppList.self, payload)
                say("APP_LIST \(l.apps.count) apps, first: \(l.apps.first?.name ?? "-")")
            case .installedApps:
                let l = try Wire.decode(InstalledApps.self, payload)
                say("INSTALLED_APPS \(l.apps.count) apps, first: \(l.apps.first?.name ?? "-")")
            default:
                say("OTHER \(type)")
            }
        } catch {
            say("DECODE_ERROR \(type): \(error)")
        }
    }

    func finishAuth(code: String?) throws {
        guard let ack else { return }
        framed.channel = try Handshake.channel(ephemeral: ephemeral, peerEphemeral: ack.ephemeralKey,
                                               transcript: transcript, code: code, isServer: false)
        framed.send(.auth, json: Auth(signature: identity.sign(transcript)))
    }

    func sendTestMessages() {
        // Pointer events stay inside the dry-run host: it logs them instead of injecting them.
        let events: [InputEvent] = [
            .pointerMove(x: 0.25, y: 0.75),
            .pointerButton(x: 0.5, y: 0.5, button: .left, down: true, clickCount: 1),
            .pointerButton(x: 0.5, y: 0.5, button: .left, down: false, clickCount: 1),
            .scroll(x: 0.5, y: 0.5, dx: 0, dy: 0.1),
            .key(code: 8, down: true, modifiers: [.command, .shift]),
            .key(code: 8, down: false, modifiers: [.command, .shift]),
            .text("hola ñandú 👍"),
            .tap(x: 0.1, y: 0.2, button: .right, clickCount: 2),
        ]
        for e in events {
            say("SENT_INPUT \(String(data: Wire.encode(e), encoding: .utf8)!)")
            framed.send(.input, json: e)
        }
        framed.send(.clipboard, json: ClipboardPayload(text: "hola desde Swift ñ"))
        framed.send(.clipboardRequest)
        framed.send(.menuRequest)
        framed.send(.appListRequest)
        framed.send(.installedAppsRequest)
        pingSent = Date()
        framed.send(.ping, Data("interop".utf8))
        framed.send(.screenSize, json: ScreenSize(pixelWidth: 1179, pixelHeight: 2556, density: 2))
    }

    func decode(_ p: VideoPacket) {
        if p.isKeyframe, !p.parameterSets.isEmpty {
            let datas = p.parameterSets.map { $0 as NSData }
            let pointers = datas.map { $0.bytes.assumingMemoryBound(to: UInt8.self) }
            let sizes = datas.map { $0.length }
            var f: CMVideoFormatDescription?
            let st = withExtendedLifetime(datas) {
                CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: kCFAllocatorDefault, parameterSetCount: pointers.count,
                                                                    parameterSetPointers: pointers, parameterSetSizes: sizes,
                                                                    nalUnitHeaderLength: 4, formatDescriptionOut: &f)
            }
            if st != noErr { say("FORMAT_ERROR \(st)"); return }
            if let f, format == nil || !CMFormatDescriptionEqual(f, otherFormatDescription: format!) {
                format = f
                let dims = CMVideoFormatDescriptionGetDimensions(f)
                say("FORMAT \(dims.width)x\(dims.height)")
                if let s = session { VTDecompressionSessionInvalidate(s) }
                var s: VTDecompressionSession?
                let attrs = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA] as CFDictionary
                let r = VTDecompressionSessionCreate(allocator: nil, formatDescription: f, decoderSpecification: nil,
                                                     imageBufferAttributes: attrs, outputCallback: nil, decompressionSessionOut: &s)
                if r != noErr { say("VT_CREATE_ERROR \(r)"); return }
                session = s
            }
        }
        guard let format, let session else { return }
        var block: CMBlockBuffer?
        let len = p.sampleData.count
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: len,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: len, flags: 0, blockBufferOut: &block) == noErr, let block else { return }
        _ = p.sampleData.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block,
                                                                         offsetIntoDestination: 0, dataLength: len) }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: CMTimeValue(p.ptsMicros), timescale: 1_000_000),
                                        decodeTimeStamp: .invalid)
        var sizes = [len]
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: 1,
                                        sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1,
                                        sampleSizeArray: &sizes, sampleBufferOut: &sample) == noErr, let sample else { return }
        let st = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { [self] status, _, image, _, _ in
            if status != noErr || image == nil { decodeErrors += 1; return }
            decodedFrames += 1
            if !wrotePNG, let image { wrotePNG = true; writePNG(image) }
        }
        if st != noErr { decodeErrors += 1 }
    }

    func writePNG(_ image: CVImageBuffer) {
        let ci = CIImage(cvImageBuffer: image)
        guard let cg = CIContext().createCGImage(ci, from: ci.extent) else { return }
        let url = URL(fileURLWithPath: outDir + "/decoded.png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, cg, nil)
        CGImageDestinationFinalize(dest)
        say("PNG \(url.path) \(cg.width)x\(cg.height)")
    }

    func finish() {
        if let session { VTDecompressionSessionWaitForAsynchronousFrames(session) }
        say("VIDEO packets=\(packets) keyframes=\(keyframes) decoded=\(decodedFrames) decodeErrors=\(decodeErrors)")
        framed.close()
        exit(decodedFrames > 0 && decodeErrors == 0 ? 0 : 1)
    }
}

// MARK: - Host

final class InteropHost {
    let queue = DispatchQueue(label: "interop.host")
    let identity = Identity(privateKey: Curve25519.Signing.PrivateKey())
    let hostID = UUID().uuidString
    let outDir: String
    var listener: NWListener?
    var conns: [FramedConnection] = []

    init(outDir: String) { self.outDir = outDir }

    func start(port: UInt16) throws {
        let params = FramedConnection.tcpParameters()
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        let l = try NWListener(using: params)
        l.newConnectionHandler = { [self] c in accept(c) }
        l.stateUpdateHandler = { s in say("LISTENER \(s)") }
        l.start(queue: queue)
        listener = l
    }

    func accept(_ c: NWConnection) {
        let framed = FramedConnection(connection: c, queue: queue)
        conns.append(framed)
        var hello: Hello?
        var transcript = Data()
        var streaming = false
        framed.onDecryptFailure = {
            say("WRONG_CODE")
            framed.sendFinal(.authFailed, Wire.encode(AuthFailed(reason: "Wrong code."))) { framed.close() }
        }
        framed.onClose = { e in say("CLIENT_CLOSED \(String(describing: e))") }
        framed.onFrame = { [self] type, payload in
            do {
                switch (streaming, type) {
                case (false, .hello):
                    let h = try Wire.decode(Hello.self, payload)
                    hello = h
                    say("HELLO \(h.deviceName) \(h.screenPixelWidth)x\(h.screenPixelHeight) fps=\(h.maxFPS) codecs=\(h.codecs.map(\.rawValue)) density=\(h.density ?? -1)")
                    let eph = Curve25519.KeyAgreement.PrivateKey()
                    transcript = Handshake.transcript(clientEphemeral: h.ephemeralKey, serverEphemeral: eph.publicKey.rawRepresentation,
                                                      clientIdentity: h.identityKey, serverIdentity: identity.publicKey)
                    let code = Handshake.randomCode()
                    try Data("\(code)\n".utf8).write(to: URL(fileURLWithPath: outDir + "/code.txt"))
                    framed.send(.helloAck, json: HelloAck(hostName: "Swift interop host", hostID: hostID,
                                                          ephemeralKey: eph.publicKey.rawRepresentation,
                                                          identityKey: identity.publicKey, signature: identity.sign(transcript),
                                                          needsCode: true))
                    framed.channel = try Handshake.channel(ephemeral: eph, peerEphemeral: h.ephemeralKey, transcript: transcript,
                                                           code: code, isServer: true)
                case (false, .auth):
                    let a = try Wire.decode(Auth.self, payload)
                    let ok = Identity.verify(signature: a.signature, data: transcript, publicKey: hello!.identityKey)
                    say("AUTH signatureValid=\(ok)")
                    guard ok else { framed.close(); return }
                    streaming = true
                    framed.send(.sessionConfig, json: SessionConfig(pixelWidth: 1280, pixelHeight: 720, fps: 60, codec: .h264))
                    framed.send(.agentState, json: AgentState())
                    let packet = VideoPacket(isKeyframe: true, ptsMicros: 123_456, parameterSets: [Data([0x67, 1, 2, 3]), Data([0x68, 4])],
                                             sampleData: Data([0, 0, 0, 2, 0x65, 0x88]))
                    framed.sendVideo(packet)
                case (true, .input):
                    let e = try Wire.decode(InputEvent.self, payload)
                    say("INPUT \(e)")
                case (true, .ping):
                    framed.send(.pong, payload)
                case (true, .requestKeyframe):
                    say("REQUEST_KEYFRAME")
                case (true, .clipboard):
                    say("CLIPBOARD \(try Wire.decode(ClipboardPayload.self, payload).text)")
                    framed.send(.clipboard, json: ClipboardPayload(text: "desde el host Swift ✓"))
                case (true, .screenSize):
                    let s = try Wire.decode(ScreenSize.self, payload)
                    say("SCREEN_SIZE \(s.pixelWidth)x\(s.pixelHeight) density=\(s.density ?? -1)")
                default:
                    say("UNEXPECTED \(type)")
                }
            } catch {
                say("DECODE_ERROR \(type): \(error)")
                framed.close()
            }
        }
        framed.start()
    }
}

let args = CommandLine.arguments
guard args.count >= 2 else { say("usage: viewer <host> <port> <seconds> <outdir> | host <port> <outdir>"); exit(2) }
if args[1] == "viewer", args.count >= 6 {
    let v = InteropViewer(host: args[2], port: UInt16(args[3])!, seconds: Double(args[4])!, outDir: args[5])
    v.start()
    withExtendedLifetime(v) { dispatchMain() }
} else if args[1] == "host", args.count >= 4 {
    let h = InteropHost(outDir: args[3])
    try h.start(port: UInt16(args[2])!)
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { exit(0) }
    withExtendedLifetime(h) { dispatchMain() }
}
