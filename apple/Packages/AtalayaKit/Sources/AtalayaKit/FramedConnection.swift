import Foundation
import Network

public enum FramingError: Error {
    case badHeader
    case unexpectedEncrypted
    case decryptFailed
}

/// Length-prefixed frames over a TCP NWConnection, encrypted once `channel` is set.
/// Frame: u32 payload length (big-endian), u8 MessageType, payload.
/// All sending, sealing and callbacks happen on `queue`.
public final class FramedConnection {
    public let connection: NWConnection
    public let queue: DispatchQueue
    public var channel: SecureChannel?

    public var onReady: (() -> Void)?
    public var onFrame: ((MessageType, Data) -> Void)?
    public var onClose: ((Error?) -> Void)?
    /// If set, called instead of closing when an encrypted frame fails to open (used to count wrong pairing codes).
    public var onDecryptFailure: (() -> Void)?
    /// Called when a video frame was dropped because the link is congested; the sender should force a keyframe.
    public var onVideoCongested: (() -> Void)?

    public static let maxPayload = 32 * 1024 * 1024
    public var maxVideoInFlight = 3
    public var maxAudioBacklog = 512 * 1024
    public var maxAudioInFlight = 8

    public private(set) var videoSent: UInt64 = 0
    public private(set) var videoDropped: UInt64 = 0
    public private(set) var audioSent: UInt64 = 0
    public private(set) var audioDropped: UInt64 = 0

    private var closed = false
    private var videoInFlight = 0
    private var videoBroken = false
    private var audioInFlight = 0
    private var audioBytesInFlight = 0

    public init(connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    public static func tcpParameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        let params = NWParameters(tls: nil, tcp: tcp)
        params.includePeerToPeer = true
        params.serviceClass = .interactiveVideo
        return params
    }

    public func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.onReady?()
                self.readHeader()
            case .failed(let error):
                self.close(error)
            case .cancelled:
                self.close(nil)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    // MARK: Receiving

    private func readHeader() {
        connection.receive(minimumIncompleteLength: 5, maximumLength: 5) { [weak self] data, _, isComplete, error in
            guard let self, !self.closed else { return }
            if let error { self.close(error); return }
            guard let data, data.count == 5 else {
                self.close(isComplete ? nil : FramingError.badHeader)
                return
            }
            let b = [UInt8](data)
            let length = Int(b[0]) << 24 | Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3])
            guard length <= Self.maxPayload else {
                self.close(FramingError.badHeader)
                return
            }
            // Un tipo desconocido no cierra la conexión: se descifra igual (para no desfasar el contador)
            // y se ignora. Así un host o visor viejo convive con mensajes nuevos (docs/protocolo.md).
            let rawType = b[4]
            if length == 0 {
                self.deliver(rawType, Data())
                if !self.closed { self.readHeader() }
            } else {
                self.readBody(rawType: rawType, length: length)
            }
        }
    }

    private func readBody(rawType: UInt8, length: Int) {
        connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] data, _, _, error in
            guard let self, !self.closed else { return }
            if let error { self.close(error); return }
            guard let data, data.count == length else { self.close(FramingError.badHeader); return }
            self.deliver(rawType, data)
            if !self.closed { self.readHeader() }
        }
    }

    private func deliver(_ rawType: UInt8, _ payload: Data) {
        let type = MessageType(rawValue: rawType)
        if let type, type.isPlaintext {
            onFrame?(type, payload)
            return
        }
        guard let channel else { close(type == nil ? FramingError.badHeader : FramingError.unexpectedEncrypted); return }
        do {
            let plain = try channel.open(type: rawType, payload)
            if let type { onFrame?(type, plain) }   // desconocido: ya avanzó el contador, se ignora
        } catch {
            if let handler = onDecryptFailure {
                closed = true   // stop reading; handler decides how to finish
                handler()
            } else {
                close(FramingError.decryptFailed)
            }
        }
    }

    // MARK: Sending

    /// Un marco: u32 BE largo de la carga | u8 tipo | carga (ya cifrada si no es del saludo).
    public static func frame(_ type: UInt8, _ payload: Data) -> Data {
        var frame = Data(capacity: payload.count + 5)
        frame.appendBigEndian(UInt32(payload.count))
        frame.append(type)
        frame.append(payload)
        return frame
    }

    public func send(_ type: MessageType, _ payload: Data = Data(), completion: (() -> Void)? = nil) {
        queue.async { self.sendNow(type, payload, isVideo: false, audioFrameBytes: 0, completion: completion) }
    }

    public func send<T: Encodable>(_ type: MessageType, json value: T, completion: (() -> Void)? = nil) {
        send(type, Wire.encode(value), completion: completion)
    }

    /// Keyframes always go out. Delta frames are dropped while too many frames are in flight,
    /// and then until the next keyframe (a delta frame without its reference is useless).
    public func sendVideo(_ packet: VideoPacket) {
        queue.async {
            guard !self.closed else { return }
            if !packet.isKeyframe {
                if self.videoBroken {
                    self.videoDropped += 1
                    return
                }
                if self.videoInFlight >= self.maxVideoInFlight {
                    self.videoBroken = true
                    self.videoDropped += 1
                    self.onVideoCongested?()
                    return
                }
            } else {
                self.videoBroken = false
            }
            self.videoInFlight += 1
            self.videoSent += 1
            self.sendNow(.video, packet.encoded(), isVideo: true, audioFrameBytes: 0, completion: nil)
        }
    }

    /// Drops audio frames if the send queue backs up so audio never falls far behind.
    public func sendAudio(_ packet: AudioPacket) {
        queue.async {
            guard !self.closed else { return }
            if self.audioBytesInFlight > self.maxAudioBacklog || self.audioInFlight >= self.maxAudioInFlight {
                self.audioDropped += 1
                return
            }
            let encoded = packet.encoded()
            let frameBytes = encoded.count + 21 // 5-byte frame header + 16-byte ChaChaPoly tag
            self.audioInFlight += 1
            self.audioBytesInFlight += frameBytes
            self.audioSent += 1
            self.sendNow(.audio, encoded, isVideo: false, audioFrameBytes: frameBytes, completion: nil)
        }
    }

    /// Bypasses the closed flag: used to send AuthFailed after a decrypt failure.
    public func sendFinal(_ type: MessageType, _ payload: Data, then: @escaping () -> Void) {
        queue.async {
            let frame = Self.frame(type.rawValue, payload)
            self.connection.send(content: frame, completion: .contentProcessed { _ in then() })
        }
    }

    private func sendNow(_ type: MessageType, _ payload: Data, isVideo: Bool, audioFrameBytes: Int, completion: (() -> Void)?) {
        guard !closed else {
            if isVideo { videoInFlight = max(0, videoInFlight - 1) }
            if audioFrameBytes > 0 {
                audioInFlight = max(0, audioInFlight - 1)
                audioBytesInFlight = max(0, audioBytesInFlight - audioFrameBytes)
            }
            return
        }
        var body = payload
        if !type.isPlaintext {
            guard let channel else {
                if isVideo { videoInFlight = max(0, videoInFlight - 1) }
                if audioFrameBytes > 0 {
                    audioInFlight = max(0, audioInFlight - 1)
                    audioBytesInFlight = max(0, audioBytesInFlight - audioFrameBytes)
                }
                return
            }
            do { body = try channel.seal(type: type.rawValue, payload) } catch {
                if isVideo { videoInFlight = max(0, videoInFlight - 1) }
                if audioFrameBytes > 0 {
                    audioInFlight = max(0, audioInFlight - 1)
                    audioBytesInFlight = max(0, audioBytesInFlight - audioFrameBytes)
                }
                close(error)
                return
            }
        }
        let frame = Self.frame(type.rawValue, body)
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            if isVideo { self?.videoInFlight = max(0, (self?.videoInFlight ?? 1) - 1) }
            if audioFrameBytes > 0, let self {
                self.audioInFlight = max(0, self.audioInFlight - 1)
                self.audioBytesInFlight = max(0, self.audioBytesInFlight - audioFrameBytes)
            }
            if let error { self?.close(error) }
            completion?()
        })
    }

    public func close(_ error: Error? = nil) {
        closed = true
        connection.cancel()
        let handler = onClose
        onClose = nil
        handler?(error)
    }
}
