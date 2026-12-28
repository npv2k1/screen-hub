#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import ScreenHubCore

final class FlowControllerTests: XCTestCase {
    func testStopsAtLimitAndResumesOnCumulativeAck() {
        var flow = FlowController(maxInFlight: 2, timeout: 1)
        flow.didSend(ptsUs: 1, now: 0)
        XCTAssertTrue(flow.canSend(now: 0))
        flow.didSend(ptsUs: 2, now: 0)
        XCTAssertFalse(flow.canSend(now: 0.5))
        flow.didAck(ptsUs: 2)
        flow.didSend(ptsUs: 3, now: 0.5)
        XCTAssertTrue(flow.canSend(now: 0.5))
    }

    func testForgetsLostAndDroppedFrames() {
        var flow = FlowController(maxInFlight: 1, timeout: 1)
        flow.didSend(ptsUs: 1, now: 0)
        XCTAssertFalse(flow.canSend(now: 1))
        XCTAssertTrue(flow.canSend(now: 1.1))
        flow.didSend(ptsUs: 2, now: 2)
        flow.didDrop(ptsUs: 2)
        XCTAssertTrue(flow.canSend(now: 2))
    }

    func testAllowsMoreForDecodersThatHoldFrames() {
        var flow = FlowController(maxInFlight: 2, stalledMaxInFlight: 4, timeout: 1)
        // One frame left over when the picture stops is not a stall.
        flow.didSend(ptsUs: 1, now: 0)
        XCTAssertTrue(flow.canSend(now: 2))
        XCTAssertEqual(flow.maxInFlight, 2)
        flow.didSend(ptsUs: 2, now: 2)
        flow.didSend(ptsUs: 3, now: 2)
        XCTAssertFalse(flow.canSend(now: 2.5))
        XCTAssertTrue(flow.canSend(now: 3.1))
        XCTAssertEqual(flow.maxInFlight, 4)
    }
}

final class KeepAwakeTests: XCTestCase {
    func testFillsGapsUntilNothingChanges() {
        var keepAwake = KeepAwake()
        XCTAssertFalse(keepAwake.isDue(now: 0))
        keepAwake.didChange(now: 1)
        XCTAssertTrue(keepAwake.isDue(now: 1))
        keepAwake.didSend(now: 1)
        XCTAssertFalse(keepAwake.isDue(now: 1.01))
        XCTAssertTrue(keepAwake.isDue(now: 1.02))
        XCTAssertFalse(keepAwake.isDue(now: 11))
    }
}

final class DisplaySizingTests: XCTestCase {
    private func size(_ w: Int, _ h: Int) -> [Int]? {
        DisplaySizing(screenWidth: w, screenHeight: h).map { [$0.pixelsWide, $0.pixelsHigh] }
    }

    func testFitsScreens() {
        XCTAssertEqual(size(2340, 1080), [2340, 1080])
        XCTAssertEqual(size(1080, 2340), [1080, 2340])
        XCTAssertEqual(size(3088, 1440), [2560, 1192])
        XCTAssertEqual(size(2560, 1600), [2560, 1600])
        XCTAssertEqual(size(2960, 1848), [2560, 1600])
        XCTAssertEqual(size(1277, 803), [1276, 804])
    }

    func testRejectsNonsense() {
        XCTAssertNil(size(0, 0))
        XCTAssertNil(size(100_000, 1080))
    }
}

final class AdbTests: XCTestCase {
    func testParsesDevices() {
        let output = "* daemon started successfully\nList of devices attached\nR5CT\tdevice\nemulator-5554\tunauthorized\n\n"
        XCTAssertEqual(AdbDevice.parse(output), [
            AdbDevice(serial: "R5CT", state: "device"), AdbDevice(serial: "emulator-5554", state: "unauthorized"),
        ])
        XCTAssertEqual(AdbDevice.parse("List of devices attached\r\n\r\n"), [])
    }

    func testPrefersConfiguredSdk() {
        let paths = AdbDevice.candidatePaths(home: "/Users/a", environment: ["ANDROID_HOME": "/sdk", "PATH": "/x:/y"])
        XCTAssertEqual(paths.first, "/sdk/platform-tools/adb")
        XCTAssertEqual(paths.last, "/y/adb")
    }
}

final class AnnexBTests: XCTestCase {
    func testConvertsEveryNal() {
        XCTAssertEqual(AnnexB.fromAVCC(Data([0, 0, 0, 2, 9, 8, 0, 0, 0, 1, 7])), Data([0, 0, 0, 1, 9, 8, 0, 0, 0, 1, 7]))
    }

    func testRejectsWrongLengths() {
        XCTAssertNil(AnnexB.fromAVCC(Data([0, 0, 0, 5, 1])))
        XCTAssertNil(AnnexB.fromAVCC(Data([0, 0])))
    }
}

final class GestureMapperTests: XCTestCase {
    private var mapper = GestureMapper(size: CGSize(width: 1000, height: 500))

    private func send(_ points: [(Int, Double, Double)], cancelled: Bool = false, at now: TimeInterval = 0) -> [GestureAction] {
        mapper.update(touches: points.map { Touch(id: $0.0, x: $0.1 / 1000, y: $0.2 / 500) }, cancelled: cancelled, now: now)
    }

    private func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

    func testTapClicksWhereItStarted() {
        XCTAssertEqual(send([(0, 100, 50)]), [.move(p(100, 50))])
        XCTAssertEqual(send([(0, 103, 50)]), [])
        XCTAssertEqual(send([]), [.down(p(100, 50), clicks: 1), .up(p(100, 50), clicks: 1)])
    }

    func testQuickSecondTapIsDoubleClick() {
        _ = send([(0, 100, 50)], at: 0); _ = send([], at: 0.1)
        _ = send([(0, 104, 50)], at: 0.2)
        XCTAssertEqual(send([], at: 0.3).last, .up(p(104, 50), clicks: 2))
        _ = send([(0, 104, 50)], at: 5)
        XCTAssertEqual(send([], at: 5.1).last, .up(p(104, 50), clicks: 1))
    }

    func testMoveDragsAndReleases() {
        _ = send([(0, 100, 50)])
        XCTAssertEqual(send([(0, 120, 50)]), [.down(p(100, 50), clicks: 1), .drag(p(120, 50), clicks: 1)])
        XCTAssertEqual(send([(0, 140, 50), (1, 500, 250)]), [.drag(p(140, 50), clicks: 1)])
        XCTAssertEqual(send([(1, 500, 250)]), [.up(p(140, 50), clicks: 1)])
        XCTAssertEqual(send([(1, 700, 250)]), [])
        XCTAssertEqual(send([]), [])
        XCTAssertEqual(send([(0, 10, 10)]), [.move(p(10, 10))])
    }

    func testCancelReleasesDragButNeverClicks() {
        _ = send([(0, 100, 50)])
        XCTAssertEqual(send([], cancelled: true), [])
        _ = send([(0, 100, 50)]); _ = send([(0, 200, 50)])
        XCTAssertEqual(send([], cancelled: true), [.up(p(200, 50), clicks: 1)])
    }

    func testTwoFingersScrollWithoutClicking() {
        _ = send([(0, 100, 100)])
        XCTAssertEqual(send([(0, 100, 100), (1, 200, 100)]), [])
        XCTAssertEqual(send([(0, 100, 104), (1, 200, 104)]), [])
        XCTAssertEqual(send([(0, 100, 120), (1, 200, 120)]), [.scroll(at: p(150, 100), dx: 0, dy: 20)])
        XCTAssertEqual(send([(0, 100, 125), (1, 200, 125)]), [.scroll(at: p(150, 100), dx: 0, dy: 5)])
        XCTAssertEqual(send([(1, 200, 125)]), [], "lifting one finger must not jump")
        XCTAssertEqual(send([]), [])
    }

    func testTwoFingerTapRightClicks() {
        _ = send([(0, 100, 100)]); _ = send([(0, 100, 100), (1, 200, 100)]); _ = send([(1, 200, 100)])
        XCTAssertEqual(send([]), [.rightClick(p(150, 100))])
    }
}

final class PairingTests: XCTestCase {
    private let fingerprint = String(repeating: "a1b2c3d4", count: 8)
    private let token = String(repeating: "0f", count: 32)

    func testRoundTripsUnicodeAndSpecialCharacters() {
        let info = PairingInfo(
            host: "192.168.1.20",
            port: Wire.tlsPort,
            token: token,
            fingerprint: fingerprint.uppercased(),
            name: "MacBook của Nam & Co? =+"
        )
        let uri = info.uri()
        XCTAssertTrue(uri.hasPrefix("screenhub://pair?v=1&"))
        let parsed = PairingInfo.parse(uri)
        XCTAssertEqual(parsed, info)
        XCTAssertEqual(parsed?.fingerprint, fingerprint)
        XCTAssertEqual(parsed?.fingerprintPrefix, "a1b2c3d4a1b2c3d4")
    }

    func testTruncatesLongUTF8NamesCleanly() {
        let longName = String(repeating: "ế", count: 30) // 3 bytes each = 90 bytes
        let info = PairingInfo(host: "10.0.0.5", port: 38471, token: token, fingerprint: fingerprint, name: longName)
        XCTAssertLessThanOrEqual(info.name.utf8.count, PairingInfo.maxNameUTF8Bytes)
        XCTAssertEqual(info.name.count, 16)
        XCTAssertEqual(PairingInfo.parse(info.uri()), info)
    }

    func testDefaultsMissingNameToMac() {
        let raw = "screenhub://pair?v=1&h=192.168.0.10&p=38471&t=\(token)&f=\(fingerprint.uppercased())"
        let parsed = PairingInfo.parse(raw)
        XCTAssertEqual(parsed?.name, "Mac")
        XCTAssertEqual(parsed?.fingerprint, fingerprint)
    }

    func testRejectsMalformedURIs() {
        let validBase = "screenhub://pair?v=1&h=192.168.1.2&p=38471&t=\(token)&f=\(fingerprint)"
        XCTAssertNotNil(PairingInfo.parse(validBase))
        XCTAssertNil(PairingInfo.parse("http://pair?v=1&h=192.168.1.2&p=38471&t=\(token)&f=\(fingerprint)"))
        XCTAssertNil(PairingInfo.parse("screenhub://other?v=1&h=192.168.1.2&p=38471&t=\(token)&f=\(fingerprint)"))
        XCTAssertNil(PairingInfo.parse("screenhub://pair?v=2&h=192.168.1.2&p=38471&t=\(token)&f=\(fingerprint)"))
        XCTAssertNil(PairingInfo.parse("screenhub://pair?v=1&h=&p=38471&t=\(token)&f=\(fingerprint)"))
        XCTAssertNil(PairingInfo.parse("screenhub://pair?v=1&h=192.168.1.2&p=0&t=\(token)&f=\(fingerprint)"))
        XCTAssertNil(PairingInfo.parse("screenhub://pair?v=1&h=192.168.1.2&p=70000&t=\(token)&f=\(fingerprint)"))
        XCTAssertNil(PairingInfo.parse("screenhub://pair?v=1&h=192.168.1.2&p=38471&t=&f=\(fingerprint)"))
        XCTAssertNil(PairingInfo.parse("screenhub://pair?v=1&h=192.168.1.2&p=38471&t=\(token)&f=abcd"))
        XCTAssertNil(PairingInfo.parse("screenhub://pair?v=1&h=192.168.1.2&p=38471&t=\(token)&f=\(String(repeating: "z", count: 64))"))
    }

    func testSelectsBestLanAddress() {
        let candidates: [(interface: String, address: String)] = [
            ("lo0", "127.0.0.1"),
            ("utun3", "10.8.0.2"),
            ("awdl0", "192.168.2.5"),
            ("en0", "169.254.10.20"),
            ("bridge100", "192.168.64.1"),
            ("en5", "172.20.10.3"),
            ("en0", "192.168.1.25"),
        ]
        XCTAssertEqual(PairingInfo.selectLanAddress(candidates), "192.168.1.25")
        XCTAssertEqual(PairingInfo.selectLanAddress([("utun0", "10.0.0.1"), ("bridge100", "192.168.64.1")]), "192.168.64.1")
        XCTAssertEqual(PairingInfo.selectLanAddress([("en1", "10.0.1.9"), ("bridge100", "192.168.64.1")]), "10.0.1.9")
        XCTAssertNil(PairingInfo.selectLanAddress([("lo0", "127.0.0.1"), ("utun0", "10.0.0.2"), ("en0", "169.254.1.2")]))
    }
}

