import Foundation

/// The virtual display that fits a phone's screen.
public struct DisplaySizing: Equatable {
    public var pixelsWide: Int
    public var pixelsHigh: Int

    /// Keeps the phone's shape but limits the short side to 1600 pixels and the long side to 2560,
    /// which H.264 hardware handles at 60 fps. Both sides are multiples of 4, so that a HiDPI mode
    /// (half the size) is still even. Returns nil for sizes that cannot be a real screen.
    public init?(screenWidth: Int, screenHeight: Int) {
        let long = max(screenWidth, screenHeight), short = min(screenWidth, screenHeight)
        guard short >= 240, long <= 16384 else { return nil }
        let scale = min(1, 1600 / Double(short), 2560 / Double(long))
        func fit(_ side: Int) -> Int { Int((Double(side) * scale / 4).rounded()) * 4 }
        pixelsWide = fit(screenWidth)
        pixelsHigh = fit(screenHeight)
    }

    public func bitrate(fps: Int) -> Int {
        min(max(pixelsWide * pixelsHigh * fps * 15 / 100, 8_000_000), 50_000_000)
    }
}
