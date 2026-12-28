import AppKit
import ScreenHubCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var host: Host!
    private var adb: AdbBridge!
    private var tlsIdentity: TlsIdentity?
    private var lanPort: UInt16?
    private var token = ""
    private lazy var pairingWindow = PairingWindow()
    private var hostStatus = HostStatus.waiting
    private var adbStatus = AdbStatus.noDevice
    private var latency: Double?

    func applicationDidFinishLaunching(_: Notification) {
        Settings.registerDefaults()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        token = Settings.token()
        tlsIdentity = TlsIdentity.loadOrCreate()
        host = Host(token: token, hiDPI: Settings.hiDPI, tlsIdentity: tlsIdentity)
        host.onStatus = { [weak self] in self?.update(host: $0) }
        host.onLatency = { [weak self] in self?.latency = $0 }
        host.onLanState = { [weak self] in self?.lanPort = $0 }
        adb = AdbBridge(token: token, autoOpen: Settings.autoOpen)
        adb.onStatus = { [weak self] in self?.adbStatus = $0 }

        updateIcon()
        // Ask on first launch: without these permissions the picture or the touches are missing.
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
        if !AXIsProcessTrusted() { requestAccessibility() }
        host.start()
        adb.start()
    }

    private func update(host status: HostStatus) {
        hostStatus = status
        latency = nil
        if case .connected = status {
            adb.setPaused(true)
            pairingWindow.close()
        } else {
            adb.setPaused(false)
        }
        updateIcon()
    }

    private func updateIcon() {
        var symbol = "rectangle.on.rectangle"
        if case .connected = hostStatus { symbol = "rectangle.fill.on.rectangle.fill" }
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Screen Hub")
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        statusLines().forEach { line in
            let item = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        if !CGPreflightScreenCaptureAccess() {
            add("Allow Screen Recording…", #selector(openScreenRecording))
        }
        if !AXIsProcessTrusted() {
            add("Allow Accessibility for Touch…", #selector(openAccessibility))
        }
        menu.addItem(.separator())
        let pairItem = NSMenuItem(title: "Pair over Wi-Fi (QR Code)…", action: #selector(showPairingQR), keyEquivalent: "")
        pairItem.target = self
        pairItem.isEnabled = tlsIdentity != nil && lanPort != nil
        menu.addItem(pairItem)
        menu.addItem(.separator())
        add("Open on Phone", #selector(openOnPhone))
        add("Open When Plugged In", #selector(toggleAutoOpen), on: Settings.autoOpen)
        add("Larger Text (HiDPI)", #selector(toggleHiDPI), on: Settings.hiDPI)
        menu.addItem(.separator())
        add("Quit Screen Hub", #selector(quit), key: "q")
    }

    private func add(_ title: String, _ action: Selector, on: Bool = false, key: String = "") {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.state = on ? .on : .off
        menu.addItem(item)
    }

    private func statusLines() -> [String] {
        switch hostStatus {
        case let .connected(device, width, height):
            let size = "\(width) × \(height)"
            return ["Connected to \(device)", latency.map { "\(size), \(Int($0.rounded())) ms" } ?? size]
        case let .failed(message):
            return [message]
        case .waiting:
            switch adbStatus {
            case .unauthorized: return ["Allow USB debugging on the phone"]
            case .appMissing: return ["Install the Screen Hub app on the phone"]
            case .ready: return ["Phone found. Open Screen Hub on it"]
            case .adbMissing, .noDevice:
                if lanPort != nil {
                    return ["Waiting on Wi-Fi (no USB needed)", "Choose “Pair over Wi-Fi (QR Code)…” to link a device"]
                }
                if adbStatus == .adbMissing {
                    return ["adb not found", "Run: brew install android-platform-tools"]
                }
                return ["Plug in a phone with USB debugging on"]
            }
        }
    }

    @objc private func showPairingQR() {
        guard let tlsIdentity, let lanPort else { return }
        pairingWindow.show(token: token, fingerprint: tlsIdentity.fingerprint, port: lanPort)
    }

    @objc private func openOnPhone() { adb.openOnPhones() }

    @objc private func toggleAutoOpen() {
        Settings.autoOpen.toggle()
        adb.setAutoOpen(Settings.autoOpen)
    }

    @objc private func toggleHiDPI() {
        Settings.hiDPI.toggle()
        host.setHiDPI(Settings.hiDPI)
    }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func openScreenRecording() {
        CGRequestScreenCaptureAccess()
        openPrivacySettings("Privacy_ScreenCapture")
    }

    @objc private func openAccessibility() {
        requestAccessibility()
        openPrivacySettings("Privacy_Accessibility")
    }

    private func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    private func openPrivacySettings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
