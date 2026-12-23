import Foundation

/// Limits how many frames are between the encoder and the phone's screen.
///
/// TCP and adb buffer deeply, so without a limit a slow phone would fall further and further
/// behind. Frames are skipped before encoding, never after, so no keyframe is needed to recover.
public struct FlowController {
    public let maxInFlight: Int
    public let timeout: TimeInterval
    private var inFlight: [(ptsUs: UInt64, sentAt: TimeInterval)] = []

    public init(maxInFlight: Int = 4, timeout: TimeInterval = 1) {
        self.maxInFlight = maxInFlight
        self.timeout = timeout
    }

    /// Unacknowledged frames stop counting after `timeout`: a decoder may drop one silently.
    public mutating func canSend(now: TimeInterval) -> Bool {
        inFlight.removeAll { now - $0.sentAt > timeout }
        return inFlight.count < maxInFlight
    }

    public mutating func didSend(ptsUs: UInt64, now: TimeInterval) {
        inFlight.append((ptsUs, now))
    }

    public mutating func didAck(ptsUs: UInt64) {
        inFlight.removeAll { $0.ptsUs <= ptsUs }
    }

    /// The encoder produced nothing for this frame.
    public mutating func didDrop(ptsUs: UInt64) {
        inFlight.removeAll { $0.ptsUs == ptsUs }
    }
}
