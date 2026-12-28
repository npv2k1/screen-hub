import AppKit
import CoreImage
import ScreenHubCore

/// Displays a QR code containing the Mac's LAN address, TLS fingerprint, and pairing token.
final class PairingWindow: NSObject {
    private static let qrSize: CGFloat = 240
    private let ciContext = CIContext()

    private var window: NSWindow?
    private var qrView: NSImageView?
    private var qrContainer: NSView?
    private var subtitleLabel: NSTextField?
    private var instructionLabel: NSTextField?

    private var lastToken = ""
    private var lastFingerprint = ""
    private var lastPort: UInt16 = Wire.tlsPort

    func show(token: String, fingerprint: String, port: UInt16) {
        lastToken = token
        lastFingerprint = fingerprint
        lastPort = port

        let window = ensureWindow()
        refresh()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        window?.close()
    }

    @objc private func refresh() {
        guard let qrView, let qrContainer, let subtitleLabel, let instructionLabel else { return }
        let name = LanAddress.computerName()
        guard let ip = LanAddress.current() else {
            qrContainer.isHidden = true
            qrView.image = nil
            subtitleLabel.stringValue = name
            instructionLabel.stringValue = "Connect your Mac to Wi-Fi, then click Refresh to generate a QR code."
            return
        }

        let info = PairingInfo(host: ip, port: lastPort, token: lastToken, fingerprint: lastFingerprint, name: name)
        qrView.image = makeQRImage(from: info.uri(), size: Self.qrSize)
        qrContainer.isHidden = qrView.image == nil
        subtitleLabel.stringValue = "\(name) · \(ip):\(lastPort)"
        instructionLabel.stringValue = "Open Screen Hub on your Android device on the same Wi-Fi network, tap Scan QR Code, and point the camera here."
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }

        let width: CGFloat = 340
        let height: CGFloat = 410
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Pair over Wi-Fi"
        window.isReleasedWhenClosed = false

        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))

        let titleLabel = NSTextField(labelWithString: "Scan to Pair")
        titleLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        titleLabel.alignment = .center

        let subtitleLabel = NSTextField(labelWithString: "")
        subtitleLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.alignment = .center

        let containerSize = Self.qrSize + 24
        let qrContainer = NSView(frame: NSRect(x: 0, y: 0, width: containerSize, height: containerSize))
        qrContainer.wantsLayer = true
        qrContainer.layer?.backgroundColor = NSColor.white.cgColor
        qrContainer.layer?.cornerRadius = 12

        let qrView = NSImageView()
        qrView.imageScaling = .scaleProportionallyUpOrDown
        qrView.translatesAutoresizingMaskIntoConstraints = false
        qrContainer.addSubview(qrView)

        let instructionLabel = NSTextField(wrappingLabelWithString: "")
        instructionLabel.font = .systemFont(ofSize: 12)
        instructionLabel.textColor = .secondaryLabelColor
        instructionLabel.alignment = .center
        instructionLabel.maximumNumberOfLines = 3

        let refreshButton = NSButton(title: "Refresh", target: self, action: #selector(refresh))
        refreshButton.bezelStyle = .rounded

        let stack = NSStackView(views: [titleLabel, subtitleLabel, qrContainer, instructionLabel, refreshButton])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),

            qrContainer.widthAnchor.constraint(equalToConstant: containerSize),
            qrContainer.heightAnchor.constraint(equalToConstant: containerSize),
            qrView.centerXAnchor.constraint(equalTo: qrContainer.centerXAnchor),
            qrView.centerYAnchor.constraint(equalTo: qrContainer.centerYAnchor),
            qrView.widthAnchor.constraint(equalToConstant: Self.qrSize),
            qrView.heightAnchor.constraint(equalToConstant: Self.qrSize),

            instructionLabel.widthAnchor.constraint(equalToConstant: 280),
        ])

        window.contentView = content
        self.window = window
        self.qrView = qrView
        self.qrContainer = qrContainer
        self.subtitleLabel = subtitleLabel
        self.instructionLabel = instructionLabel
        return window
    }

    private func makeQRImage(from string: String, size: CGFloat) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(string.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage,
              let cgImage = ciContext.createCGImage(output, from: output.extent)
        else { return nil }

        let target = NSSize(width: size, height: size)
        let image = NSImage(size: target)
        image.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .none
        NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            .draw(in: NSRect(origin: .zero, size: target))
        image.unlockFocus()
        return image
    }
}
