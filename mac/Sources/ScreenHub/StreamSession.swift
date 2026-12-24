import CoreMedia
import CVirtualDisplay
import Foundation
import ScreenCaptureKit
import ScreenHubCore

/// Captures one virtual display, sends it to one phone and turns touches into mouse events.
/// Everything runs on `queue`.
final class StreamSession: NSObject, SCStreamOutput, SCStreamDelegate {
    static let fps = 60

    /// Time from capture until the phone reports the frame as decoded, including the way back.
    var onLatency: ((_ milliseconds: Double) -> Void)?

    private let client: ClientConnection
    private let display: SHVirtualDisplay
    private let sizing: DisplaySizing
    private let queue: DispatchQueue
    private let encoder: H264Encoder
    private let injector: InputInjector
    private var gestures: GestureMapper

    private var stream: SCStream?
    private var timer: DispatchSourceTimer?
    private var stopped = false

    private var flow = FlowController()
    private var keepAwake = KeepAwake()
    private var latest: (buffer: CVPixelBuffer, ptsUs: UInt64)?
    private var latestIsUnsent = false
    private var repeats = 0
    private var lastPtsUs: UInt64 = 0
    private var lastEncodeAt: TimeInterval = 0
    private var sentParameterSets: Data?

    private var latencies: [Double] = []

    init?(client: ClientConnection, display: SHVirtualDisplay, sizing: DisplaySizing, hiDPI: Bool, queue: DispatchQueue) {
        guard let encoder = H264Encoder(width: sizing.pixelsWide, height: sizing.pixelsHigh, fps: Self.fps, bitrate: sizing.bitrate(fps: Self.fps))
        else { return nil }
        self.client = client
        self.display = display
        self.sizing = sizing
        self.queue = queue
        self.encoder = encoder
        let scale = hiDPI ? 2 : 1
        let size = CGSize(width: sizing.pixelsWide / scale, height: sizing.pixelsHigh / scale)
        injector = InputInjector(displayID: display.displayID, size: size)
        gestures = GestureMapper(size: size)
    }

    func start() {
        findDisplay(attemptsLeft: 20)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: KeepAwake.interval)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        timer?.cancel()
        stream?.stopCapture { _ in }
        stream = nil
        latest = nil
        // Do not leave the mouse button pressed.
        gestures.update(touches: [], cancelled: true, now: Self.now()).forEach(injector.perform)
    }

    func handle(_ message: ClientMessage) {
        switch message {
        case .hello:
            break
        case let .touch(cancelled, touches):
            keepAwake.didChange(now: Self.now())
            gestures.update(touches: touches, cancelled: cancelled, now: Self.now()).forEach(injector.perform)
        case let .ack(ptsUs):
            flow.didAck(ptsUs: ptsUs)
            reportLatency(since: ptsUs)
            if latestIsUnsent { encodeLatest() }
        }
    }

    // MARK: Capture

    /// ScreenCaptureKit needs a moment before it lists a new display.
    private func findDisplay(attemptsLeft: Int) {
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [weak self, queue] content, error in
            queue.async {
                guard let self, !self.stopped else { return }
                if let found = content?.displays.first(where: { $0.displayID == self.display.displayID }) {
                    self.capture(found)
                } else if attemptsLeft > 0, error == nil {
                    queue.asyncAfter(deadline: .now() + .milliseconds(150)) { [weak self] in
                        guard let self, !self.stopped else { return }
                        self.findDisplay(attemptsLeft: attemptsLeft - 1)
                    }
                } else {
                    self.fail(error)
                }
            }
        }
    }

    private func capture(_ target: SCDisplay) {
        let config = SCStreamConfiguration()
        config.width = sizing.pixelsWide
        config.height = sizing.pixelsHigh
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(Self.fps))
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        config.queueDepth = 5
        config.showsCursor = true

        let stream = SCStream(filter: SCContentFilter(display: target, excludingWindows: []), configuration: config, delegate: self)
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        } catch {
            return fail(error)
        }
        self.stream = stream
        stream.startCapture { [weak self, queue] error in
            guard let error else { return }
            queue.async { self?.fail(error) }
        }
    }

    private func fail(_ error: Error?) {
        guard !stopped else { return }
        client.close(with: .captureFailed, error?.localizedDescription ?? "The virtual display did not appear")
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { self.fail(error) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        // Other statuses carry no new picture.
        guard !stopped, type == .screen, let buffer = CMSampleBufferGetImageBuffer(sample),
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue
        else { return }
        latest = (buffer, UInt64(max(0, CMSampleBufferGetPresentationTimeStamp(sample).seconds) * 1_000_000))
        latestIsUnsent = true
        repeats = 0
        keepAwake.didChange(now: Self.now())
        encodeLatest()
    }

    // MARK: Sending

    /// Capture only delivers changes. When the picture stops changing, send the last one if it was
    /// skipped, then repeat it a few times: some decoders hold a frame until more input arrives,
    /// and the repeats sharpen the still picture.
    private func tick() {
        if latestIsUnsent {
            encodeLatest()
        } else if var still = latest, repeats < 4, Self.now() - lastEncodeAt > 0.1 {
            repeats += 1
            still.ptsUs = UInt64(Self.now() * 1_000_000)
            latest = still
            encodeLatest()
        }
        if keepAwake.isDue(now: Self.now()) {
            client.send(.keepAwake)
            keepAwake.didSend(now: Self.now())
        }
    }

    private func encodeLatest() {
        let now = Self.now()
        guard !stopped, let latest, flow.canSend(now: now) else { return }
        let ptsUs = max(latest.ptsUs, lastPtsUs + 1)
        lastPtsUs = ptsUs
        lastEncodeAt = now
        latestIsUnsent = false
        flow.didSend(ptsUs: ptsUs, now: now)
        encoder.encode(latest.buffer, ptsUs: ptsUs) { [weak self, queue] frame in
            queue.async { self?.send(frame, ptsUs: ptsUs) }
        }
    }

    private func send(_ frame: EncodedFrame?, ptsUs: UInt64) {
        guard !stopped else { return }
        guard let frame else { return flow.didDrop(ptsUs: ptsUs) }
        if let sets = frame.parameterSets, sets != sentParameterSets {
            sentParameterSets = sets
            client.send(.config(width: sizing.pixelsWide, height: sizing.pixelsHigh, parameterSets: sets))
        }
        client.send(.video(keyframe: frame.keyframe, ptsUs: ptsUs, annexB: frame.annexB))
        keepAwake.didSend(now: Self.now())
    }

    private func reportLatency(since ptsUs: UInt64) {
        latencies.append(Self.now() * 1000 - Double(ptsUs) / 1000)
        guard latencies.count >= 60 else { return }
        onLatency?(latencies.sorted()[latencies.count / 2])
        latencies.removeAll()
    }

    /// Seconds on the clock that ScreenCaptureKit stamps frames with.
    private static func now() -> TimeInterval {
        CMClockGetTime(CMClockGetHostTimeClock()).seconds
    }
}
