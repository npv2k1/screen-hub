import Foundation

/// Wire format. See protocol/PROTOCOL.md; protocol/vectors.txt pins it for both apps.
public enum Wire {
    public static let version: UInt16 = 2
    public static let port: UInt16 = 38470
    public static let tlsPort: UInt16 = 38471
    public static let bonjourType = "_screenhub._tcp"
    /// Clients only send small messages, so anything larger is a broken or hostile peer.
    public static let maxClientPayload = 4096
}

public enum ProtocolError: Error, Equatable {
    case badLength(Int)
    case truncated
    case unknownType(UInt8)
}

public struct Hello: Equatable {
    public var version: UInt16
    public var width: Int
    public var height: Int
    public var densityDpi: Int
    public var refreshHz: Int
    public var token: String
    public var deviceName: String

    public init(version: UInt16, width: Int, height: Int, densityDpi: Int, refreshHz: Int, token: String, deviceName: String) {
        self.version = version
        self.width = width
        self.height = height
        self.densityDpi = densityDpi
        self.refreshHz = refreshHz
        self.token = token
        self.deviceName = deviceName
    }
}

/// A finger, with its position as a fraction (0...1) of the screen.
public struct Touch: Equatable {
    public var id: Int
    public var x: Double
    public var y: Double

    public init(id: Int, x: Double, y: Double) {
        self.id = id
        self.x = x
        self.y = y
    }
}

public enum ClientMessage: Equatable {
    case hello(Hello)
    /// Every finger now on the screen. An empty list means that all were lifted.
    case touch(cancelled: Bool, touches: [Touch])
    /// The frame with this timestamp, and all before it, left the decoder.
    case ack(ptsUs: UInt64)

    public init(payload: Data) throws {
        var r = ByteReader(payload)
        let type = try r.u8()
        switch type {
        case 0x01:
            let version = try r.u16()
            // Later versions may lay out the rest differently: leave it to the caller to refuse them.
            guard version == Wire.version else {
                self = .hello(Hello(version: version, width: 0, height: 0, densityDpi: 0, refreshHz: 0, token: "", deviceName: ""))
                return
            }
            self = .hello(Hello(
                version: version,
                width: Int(try r.u32()), height: Int(try r.u32()),
                densityDpi: Int(try r.u32()), refreshHz: Int(try r.u16()),
                token: try r.string(), deviceName: try r.string()))
        case 0x02:
            let cancelled = try r.u8() & 1 != 0
            let count = Int(try r.u8())
            var touches: [Touch] = []
            for _ in 0..<count {
                touches.append(Touch(id: Int(try r.u8()), x: Double(try r.u16()) / 65535, y: Double(try r.u16()) / 65535))
            }
            self = .touch(cancelled: cancelled, touches: touches)
        case 0x03:
            self = .ack(ptsUs: try r.u64())
        default:
            throw ProtocolError.unknownType(type)
        }
    }
}

public enum HostErrorCode: UInt8 {
    case badVersion = 1
    case badToken = 2
    case displayFailed = 3
    case captureFailed = 4
    case replaced = 5
}

public enum HostMessage: Equatable {
    case config(width: Int, height: Int, parameterSets: Data)
    case video(keyframe: Bool, ptsUs: UInt64, annexB: Data)
    case error(HostErrorCode, String)
    /// Carries nothing. See `KeepAwake`.
    case keepAwake

    /// The complete frame, length prefix included.
    public func encoded() -> Data {
        var body = Data()
        switch self {
        case let .config(width, height, parameterSets):
            body.append(0x81)
            body.append(bigEndian: UInt32(width))
            body.append(bigEndian: UInt32(height))
            body.append(parameterSets)
        case let .video(keyframe, ptsUs, annexB):
            body.reserveCapacity(annexB.count + 10)
            body.append(0x82)
            body.append(keyframe ? 1 : 0)
            body.append(bigEndian: ptsUs)
            body.append(annexB)
        case let .error(code, message):
            body.append(0x83)
            body.append(code.rawValue)
            body.append(Data(message.utf8))
        case .keepAwake:
            body.append(0x84)
        }
        var frame = Data(capacity: body.count + 4)
        frame.append(bigEndian: UInt32(body.count))
        frame.append(body)
        return frame
    }
}

/// Splits the incoming byte stream into payloads.
public struct FrameReader {
    private var buffer = Data()

    public init() {}

    public mutating func append(_ data: Data) {
        buffer.append(data)
    }

    public mutating func next() throws -> Data? {
        guard buffer.count >= 4 else { return nil }
        let length = buffer.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        guard (1...Wire.maxClientPayload).contains(length) else { throw ProtocolError.badLength(length) }
        guard buffer.count >= 4 + length else { return nil }
        let payload = Data(buffer.dropFirst(4).prefix(length))
        buffer = Data(buffer.dropFirst(4 + length))
        return payload
    }
}

extension Data {
    mutating func append<T: FixedWidthInteger>(bigEndian value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}

struct ByteReader {
    private var rest: Data.SubSequence

    init(_ data: Data) {
        rest = data[...]
    }

    private mutating func integer<T: FixedWidthInteger>(_: T.Type) throws -> T {
        try take(MemoryLayout<T>.size).reduce(0) { $0 << 8 | T($1) }
    }

    private mutating func take(_ count: Int) throws -> Data {
        guard rest.count >= count else { throw ProtocolError.truncated }
        defer { rest = rest.dropFirst(count) }
        return Data(rest.prefix(count))
    }

    mutating func u8() throws -> UInt8 { try take(1).first! }
    mutating func u16() throws -> UInt16 { try integer(UInt16.self) }
    mutating func u32() throws -> UInt32 { try integer(UInt32.self) }
    mutating func u64() throws -> UInt64 { try integer(UInt64.self) }
    /// One length byte, then UTF-8.
    mutating func string() throws -> String { String(decoding: try take(Int(try u8())), as: UTF8.self) }
}
