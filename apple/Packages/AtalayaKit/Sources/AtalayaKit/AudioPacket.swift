import Foundation

/// Format parameters for Opus audio streaming (48 kHz stereo, 20 ms frames, 192 kbps).
public enum AudioFormat {
    public static let sampleRate = 48_000
    public static let channels = 2
    public static let frameMs = 20
    public static let frameSamples = 960
    public static let bitrate = 192_000
}

/// The viewer's microphone (MIC_AUDIO): Opus 48 kHz mono, 20 ms frames, voice bitrate.
public enum MicFormat {
    public static let sampleRate = 48_000
    public static let channels = 1
    public static let frameSamples = 960
    public static let bitrate = 48_000
}

/// Binary audio payload matching Python `AudioPacket` (`>BIQ` header + raw Opus frame):
///   u8  flags (0 normally; bit 0 = discontinuity)
///   u32 sequence number, big-endian (wraps mod 2^32)
///   u64 presentation time, microseconds, big-endian (monotonic clock)
///   ... raw Opus frame bytes (20 ms @ 48 kHz stereo)
public struct AudioPacket {
    public var flags: UInt8
    public var seq: UInt32
    public var ptsMicros: UInt64
    public var payload: Data

    public init(flags: UInt8 = 0, seq: UInt32, ptsMicros: UInt64, payload: Data) {
        self.flags = flags
        self.seq = seq
        self.ptsMicros = ptsMicros
        self.payload = payload
    }

    public func encoded() -> Data {
        var d = Data(capacity: 13 + payload.count)
        d.append(flags)
        d.appendBigEndian(seq)
        d.appendBigEndian(ptsMicros)
        d.append(payload)
        return d
    }

    public init(decoding data: Data) throws {
        var r = ByteReader(data)
        flags = try r.u8()
        seq = try r.u32()
        ptsMicros = try r.u64()
        payload = r.rest()
    }
}
