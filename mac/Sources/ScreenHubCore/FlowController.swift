import Foundation

/// Limits how many frames are between the encoder and the phone's screen.
///
/// TCP and adb buffer deeply, so without a limit a slow phone would fall further and further
/// behind. Frames are skipped before encoding, never after, so no keyframe is needed to recover.
///
/// Every waiting frame adds delay, so the limit is low. Some decoders hold frames until more input
/// arrives, which would block at that limit: they get `stalledMaxInFlight` from then on.
public struct FlowController {
    public private(set) var maxInFlight: Int
    public let stalledMaxInFlight: Int
    public let timeout: TimeInterval
    private var inFlight: [(ptsUs: UInt64, sentAt: TimeInterval)] = []

    public init(maxInFlight: Int = 3, stalledMaxInFlight: Int = 4, timeout: TimeInterval = 1) {
        self.maxInFlight = maxInFlight
        self.stalledMaxInFlight = stalledMaxInFlight
        self.timeout = timeout
    }

    /// Unacknowledged frames stop counting after `timeout`: a decoder may drop one silently.
    public mutating func canSend(now: TimeInterval) -> Bool {
        let wasFull = inFlight.count >= maxInFlight
        inFlight.removeAll { now - $0.sentAt > timeout }
        let hasRoom = inFlight.count < maxInFlight
        // Only the timeout made room, not the phone.
        if wasFull, hasRoom { maxInFlight = max(maxInFlight, stalledMaxInFlight) }
        return hasRoom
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
