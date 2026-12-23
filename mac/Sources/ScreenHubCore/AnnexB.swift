import Foundation

public enum AnnexB {
    public static let startCode = Data([0, 0, 0, 1])

    /// Replaces the 4-byte lengths that VideoToolbox writes before each NAL unit with start codes.
    /// Returns nil if the lengths do not add up.
    public static func fromAVCC(_ avcc: Data) -> Data? {
        var out = Data(avcc)
        var offset = 0
        let ok = out.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) -> Bool in
            while offset < bytes.count {
                guard offset + 4 <= bytes.count else { return false }
                let length = (0..<4).reduce(0) { $0 << 8 | Int(bytes[offset + $1]) }
                guard length > 0, offset + 4 + length <= bytes.count else { return false }
                (bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3]) = (0, 0, 0, 1)
                offset += 4 + length
            }
            return true
        }
        return ok ? out : nil
    }
}
