import Foundation

/// Binary video payload:
///   u8  flags (bit 0 = keyframe)
///   u64 presentation time, microseconds
///   u8  parameter set count, then for each: u16 length + bytes (SPS/PPS or VPS/SPS/PPS, keyframes only)
///   ... AVCC sample data (4-byte big-endian length-prefixed NAL units), to end of payload
public struct VideoPacket {
    public var isKeyframe: Bool
    public var ptsMicros: UInt64
    public var parameterSets: [Data]
    public var sampleData: Data

    public init(isKeyframe: Bool, ptsMicros: UInt64, parameterSets: [Data], sampleData: Data) {
        self.isKeyframe = isKeyframe
        self.ptsMicros = ptsMicros
        self.parameterSets = parameterSets
        self.sampleData = sampleData
    }

    public func encoded() -> Data {
        var d = Data(capacity: sampleData.count + 64)
        d.append(isKeyframe ? 1 : 0)
        d.appendBigEndian(ptsMicros)
        d.append(UInt8(min(parameterSets.count, 255)))
        for p in parameterSets.prefix(255) {
            d.appendBigEndian(UInt16(p.count))
            d.append(p)
        }
        d.append(sampleData)
        return d
    }

    public init(decoding data: Data) throws {
        var r = ByteReader(data)
        let flags = try r.u8()
        isKeyframe = flags & 1 == 1
        ptsMicros = try r.u64()
        let count = Int(try r.u8())
        var sets: [Data] = []
        for _ in 0..<count {
            let len = Int(try r.u16())
            sets.append(try r.bytes(len))
        }
        parameterSets = sets
        sampleData = r.rest()
    }
}

public enum ByteReaderError: Error { case truncated }

public struct ByteReader {
    private let bytes: [UInt8]
    private var offset = 0

    public init(_ data: Data) { bytes = [UInt8](data) }

    public mutating func u8() throws -> UInt8 {
        guard offset + 1 <= bytes.count else { throw ByteReaderError.truncated }
        defer { offset += 1 }
        return bytes[offset]
    }

    public mutating func u16() throws -> UInt16 {
        UInt16(try u8()) << 8 | UInt16(try u8())
    }

    public mutating func u32() throws -> UInt32 {
        var v: UInt32 = 0
        for _ in 0..<4 { v = v << 8 | UInt32(try u8()) }
        return v
    }

    public mutating func u64() throws -> UInt64 {
        var v: UInt64 = 0
        for _ in 0..<8 { v = v << 8 | UInt64(try u8()) }
        return v
    }

    public mutating func bytes(_ n: Int) throws -> Data {
        guard n >= 0, offset + n <= bytes.count else { throw ByteReaderError.truncated }
        defer { offset += n }
        return Data(bytes[offset..<(offset + n)])
    }

    public mutating func rest() -> Data {
        defer { offset = bytes.count }
        return Data(bytes[offset...])
    }
}

extension Data {
    public mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        var v = value.bigEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }
}
