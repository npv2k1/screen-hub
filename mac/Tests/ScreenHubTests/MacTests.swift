import CoreVideo
import CVirtualDisplay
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

    /// Catches a macOS version that changed the private API.
    func testCreatesVirtualDisplay() throws {
        guard let display = SHVirtualDisplay(
            name: "Test", pixelsWide: 2340, pixelsHigh: 1080, sizeInMillimeters: CGSize(width: 150, height: 70),
            refreshRate: 60, hiDPI: true, serialNumber: 1)
        else { throw XCTSkip("No virtual display on this machine") }
        XCTAssertNotEqual(display.displayID, 0)
        let deadline = Date().addingTimeInterval(5)
        while CGDisplayBounds(display.displayID).width == 0, Date() < deadline { usleep(100_000) }
        XCTAssertEqual(CGDisplayBounds(display.displayID).size, CGSize(width: 1170, height: 540))
    }
}
