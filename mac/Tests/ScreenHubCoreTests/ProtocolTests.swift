import XCTest
@testable import ScreenHubCore

final class ProtocolTests: XCTestCase {
    static let vectors: [String: Data] = {
        let file = URL(fileURLWithPath: #filePath)
            .appendingPathComponent("../../../../protocol/vectors.txt").standardized
        let lines = try! String(contentsOf: file, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }
        return Dictionary(uniqueKeysWithValues: lines.map { line in
            let parts = line.split(separator: " ")
            let hex = Array(parts[1])
            return (String(parts[0]), Data(stride(from: 0, to: hex.count, by: 2).map { UInt8(String(hex[$0...$0 + 1]), radix: 16)! }))
        })
    }()

    private func decode(_ name: String) throws -> ClientMessage {
        var reader = FrameReader()
        reader.append(Self.vectors[name]!)
        return try ClientMessage(payload: XCTUnwrap(reader.next()))
    }

    func testDecodesClientVectors() throws {
        XCTAssertEqual(try decode("hello"), .hello(Hello(
            version: 2, width: 2340, height: 1080, densityDpi: 420, refreshHz: 120, token: "abc123", deviceName: "Máy A")))
        XCTAssertEqual(try decode("touch"), .touch(cancelled: false, touches: [
            Touch(id: 0, x: 0, y: 1), Touch(id: 3, x: 0.2, y: 0.4),
        ]))
        XCTAssertEqual(try decode("touch_cancel"), .touch(cancelled: true, touches: []))
        XCTAssertEqual(try decode("ack"), .ack(ptsUs: 1_234_567_890_123))
    }

    func testEncodesHostVectors() {
        let sets = Data([0, 0, 0, 1, 0x67, 0x64, 0, 0x28, 0, 0, 0, 1, 0x68, 0xEE, 0x3C, 0xB0])
        XCTAssertEqual(HostMessage.config(width: 2340, height: 1080, parameterSets: sets).encoded(), Self.vectors["config"])
        XCTAssertEqual(HostMessage.video(keyframe: true, ptsUs: 1_234_567_890_123, annexB: Data([0, 0, 0, 1, 0x65, 0x88, 0x84])).encoded(),
                       Self.vectors["video"])
        XCTAssertEqual(HostMessage.error(.badToken, "wrong token").encoded(), Self.vectors["error"])
        XCTAssertEqual(HostMessage.keepAwake.encoded(), Self.vectors["keep_awake"])
    }

    func testReaderHandlesSplitAndJoinedFrames() throws {
        let stream = Self.vectors["ack"]! + Self.vectors["touch"]!
        var reader = FrameReader()
        var count = 0
        for byte in stream {
            reader.append(Data([byte]))
            while try reader.next() != nil { count += 1 }
        }
        XCTAssertEqual(count, 2)
        reader.append(stream)
        XCTAssertNotNil(try reader.next())
        XCTAssertNotNil(try reader.next())
        XCTAssertNil(try reader.next())
    }

    func testRejectsBadInput() {
        for length in [Data([0, 0, 0, 0]), Data([0xFF, 0xFF, 0xFF, 0xFF])] {
            var reader = FrameReader()
            reader.append(length)
            XCTAssertThrowsError(try reader.next())
        }
        XCTAssertThrowsError(try ClientMessage(payload: Data([0x02, 0, 5, 1])))
        XCTAssertThrowsError(try ClientMessage(payload: Data([0x7F])))
    }

    func testUnknownVersionKeepsOnlyTheVersion() throws {
        guard case let .hello(hello) = try ClientMessage(payload: Data([0x01, 0, 9])) else { return XCTFail() }
        XCTAssertEqual(hello.version, 9)
    }
}
