import Foundation

public struct AdbDevice: Equatable {
    public var serial: String
    public var state: String
    public var isReady: Bool { state == "device" }

    public init(serial: String, state: String) {
        self.serial = serial
        self.state = state
    }

    /// Parses `adb devices`.
    public static func parse(_ output: String) -> [AdbDevice] {
        output.split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("*") && !$0.hasPrefix("List of devices") }
            .compactMap { line in
                let parts = line.split(separator: "\t", maxSplits: 1)
                return parts.count == 2 ? AdbDevice(serial: String(parts[0]), state: String(parts[1])) : nil
            }
    }

    /// Where adb may be. Apps started from Finder do not get the shell's PATH.
    public static func candidatePaths(home: String, environment: [String: String]) -> [String] {
        let sdks = [environment["ANDROID_HOME"], environment["ANDROID_SDK_ROOT"], "\(home)/Library/Android/sdk"]
        return sdks.compactMap { $0 }.map { "\($0)/platform-tools/adb" }
            + ["/opt/homebrew/bin/adb", "/usr/local/bin/adb"]
            + (environment["PATH"] ?? "").split(separator: ":").map { "\($0)/adb" }
    }
}
