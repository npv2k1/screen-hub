import Foundation
import ScreenHubCore

enum AdbStatus: Equatable {
    case adbMissing
    case noDevice
    case unauthorized
    case ready(count: Int)
    case appMissing
}

/// Keeps the port forwarded on every phone plugged in, and opens the app there.
final class AdbBridge {
    private static let activity = "io.github.npv2k1.screenhub/.MainActivity"

    var onStatus: ((AdbStatus) -> Void)?

    private let token: String
    private let queue = DispatchQueue(label: "screenhub.adb", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var autoOpen: Bool
    private var paused = false
    private var opened: Set<String> = []
    private var withoutApp: Set<String> = []
    private var lastReported: AdbStatus?

    init(token: String, autoOpen: Bool) {
        self.token = token
        self.autoOpen = autoOpen
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .seconds(2))
        timer.setEventHandler { [weak self] in self?.poll() }
        timer.resume()
        self.timer = timer
    }

    func setAutoOpen(_ value: Bool) {
        queue.async { self.autoOpen = value }
    }

    /// No need to look for phones while one is connected.
    func setPaused(_ value: Bool) {
        queue.async { self.paused = value }
    }

    func openOnPhones() {
        queue.async { self.reconcile(open: { _ in true }) }
    }

    private func poll() {
        guard !paused else { return }
        reconcile(open: { self.autoOpen && !self.opened.contains($0) })
    }

    private func reconcile(open shouldOpen: (String) -> Bool) {
        guard let adb = findAdb() else { return report(.adbMissing) }
        let devices = AdbDevice.parse(run(adb, ["devices"]))
        let ready = devices.filter(\.isReady).map(\.serial)
        opened.formIntersection(ready)
        withoutApp.formIntersection(ready)
        guard !ready.isEmpty else {
            return report(devices.contains { $0.state == "unauthorized" } ? .unauthorized : .noDevice)
        }
        for serial in ready {
            // The rule is lost when the cable or the adb server restarts. Setting it again is harmless.
            _ = run(adb, ["-s", serial, "reverse", "tcp:\(Wire.port)", "tcp:\(Wire.port)"])
            guard shouldOpen(serial) else { continue }
            let output = run(adb, ["-s", serial, "shell", "am", "start", "-n", Self.activity, "--es", "token", token])
            // Without the app, try again at the next poll, so that it opens once it is installed.
            if output.contains("does not exist") {
                withoutApp.insert(serial)
            } else {
                withoutApp.remove(serial)
                opened.insert(serial)
            }
        }
        report(!withoutApp.isEmpty ? .appMissing : .ready(count: ready.count))
    }

    private func findAdb() -> String? {
        AdbDevice.candidatePaths(home: NSHomeDirectory(), environment: ProcessInfo.processInfo.environment)
            .first(where: FileManager.default.isExecutableFile)
    }

    private func run(_ adb: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: adb)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return "" }
        // adb can hang on a phone in a bad state.
        let timeout = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: timeout)
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeout.cancel()
        return String(decoding: output, as: UTF8.self)
    }

    private func report(_ status: AdbStatus) {
        guard status != lastReported else { return }
        lastReported = status
        DispatchQueue.main.async { self.onStatus?(status) }
    }
}
