import CoreVideo
import CVirtualDisplay
import Network
import ScreenHubCore
import XCTest
@testable import ScreenHub

final class MacTests: XCTestCase {
    func testEncoderStartsWithDecodableKeyframe() throws {
        let encoder = try XCTUnwrap(H264Encoder(width: 1280, height: 720, fps: 60, bitrate: 8_000_000))
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        let input = try XCTUnwrap(buffer)

        let lock = NSLock()
        var frames: [EncodedFrame?] = []
        let done = expectation(description: "every frame comes back")
        done.expectedFulfillmentCount = 3
        for index in 1...3 {
            encoder.encode(input, ptsUs: UInt64(index) * 16_667) { frame in
                lock.withLock { frames.append(frame) }
                done.fulfill()
            }
        }
        encoder.finish()
        wait(for: [done], timeout: 20)

        let first = try XCTUnwrap(frames[0])
        XCTAssertTrue(first.keyframe)
        let sets = try XCTUnwrap(first.parameterSets)
        XCTAssertEqual(sets.prefix(4), Data([0, 0, 0, 1]))
        XCTAssertEqual(sets[4] & 0x1F, 7, "SPS comes first")
        XCTAssertEqual(first.annexB.prefix(4), Data([0, 0, 0, 1]))
        XCTAssertFalse(frames[1]?.keyframe ?? false)
    }

    func testHostRefusesWrongToken() throws {
        let host = Host(token: "right", hiDPI: true)
        host.start()
        // HELLO with the token "wrong". The host refuses it before it looks at the screen size.
        let hello: [UInt8] = [1, 0, UInt8(Wire.version)] + [UInt8](repeating: 0, count: 14) + [5] + Array("wrong".utf8) + [0]
        let frame = Data([0, 0, 0, UInt8(hello.count)] + hello)

        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Wire.port)!, using: .tcp)
        defer { connection.cancel() }
        let refused = expectation(description: "error message")
        connection.send(content: frame, completion: .contentProcessed { _ in })
        connection.receive(minimumIncompleteLength: 6, maximumLength: 1024) { data, _, _, _ in
            XCTAssertEqual(data.map { Array($0[4..<6]) }, [0x83, HostErrorCode.badToken.rawValue])
            refused.fulfill()
        }
        // The host's queue has to have started listening.
        Thread.sleep(forTimeInterval: 1)
        connection.start(queue: .global())
        wait(for: [refused], timeout: 10)
        withExtendedLifetime(host) {}
    }

    /// Catches a macOS version that changed the private API. Only one display per test run: without
    /// NSApp.run(), as here, macOS does not report the modes of a second one.
    func testCreatesVirtualDisplay() throws {
        guard let display = SHVirtualDisplay(
            name: "Test", pixelsWide: 2560, pixelsHigh: 1600, sizeInMillimeters: CGSize(width: 249, height: 156),
            refreshRate: 60, hiDPI: true, serialNumber: 1)
        else { throw XCTSkip("No virtual display on this machine") }
        XCTAssertNotEqual(display.displayID, 0)
        let deadline = Date().addingTimeInterval(5)
        while CGDisplayBounds(display.displayID).width != 1280, Date() < deadline { usleep(100_000) }
        XCTAssertEqual(CGDisplayBounds(display.displayID).size, CGSize(width: 1280, height: 800))
    }
}
