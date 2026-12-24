import Foundation

/// Decides when to send a message only to keep the phone's Wi-Fi awake.
///
/// Phones switch Wi-Fi off between packets, even for some tens of milliseconds, and the next frame
/// then waits until it is back on. To save the battery, this stops some time after the last activity.
public struct KeepAwake {
    /// How often to ask `isDue`.
    public static let interval: TimeInterval = 0.02
    private static let duration: TimeInterval = 10

    private var activeAt = -TimeInterval.infinity
    private var sentAt = -TimeInterval.infinity

    public init() {}

    /// The picture changed or a finger moved.
    public mutating func didChange(now: TimeInterval) {
        activeAt = now
    }

    /// Any message keeps Wi-Fi awake.
    public mutating func didSend(now: TimeInterval) {
        sentAt = now
    }

    public func isDue(now: TimeInterval) -> Bool {
        // Timers may fire a little early.
        now - activeAt < Self.duration && now - sentAt > Self.interval * 0.75
    }
}
