import CVirtualDisplay
import Foundation
import Network
import ScreenHubCore

enum HostStatus: Equatable {
    case waiting
    case connected(device: String, width: Int, height: Int)
    case failed(String)
}

/// Listens for phones and runs one session at a time. Everything runs on `queue`,
/// except the callbacks, which come on the main queue.
final class Host {
    /// Keeping the display for a moment lets a short disconnect pass without moving windows.
    private static let displayGracePeriod = 10

    var onStatus: ((HostStatus) -> Void)?
    var onLatency: ((Double) -> Void)?

    private struct DisplayKey: Equatable {
        var device: String
        var sizing: DisplaySizing
        var hiDPI: Bool
    }

    private let token: String
    private let queue = DispatchQueue(label: "screenhub.session", qos: .userInteractive)
    private var listener: NWListener?
    private var hiDPI: Bool
    private var pending: [ObjectIdentifier: ClientConnection] = [:]
    private var active: (client: ClientConnection, session: StreamSession)?
    private var display: (key: DisplayKey, display: SHVirtualDisplay)?
    private var displayRelease: DispatchWorkItem?

    init(token: String, hiDPI: Bool) {
        self.token = token
        self.hiDPI = hiDPI
    }

    func start() {
        queue.async { self.listen() }
    }

    /// Disconnects the phone, which comes back by itself and gets a display with the new setting.
    func setHiDPI(_ value: Bool) {
        queue.async {
            self.hiDPI = value
            self.active?.client.close()
        }
    }

    private func listen() {
        do {
            let tcp = NWProtocolTCP.Options()
            tcp.noDelay = true
            let parameters = NWParameters(tls: nil, tcp: tcp)
            parameters.allowLocalEndpointReuse = true
            // Loopback only: phones arrive through adb.
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Wire.port)!)
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] in self?.accept($0) }
            listener.stateUpdateHandler = { [weak self] state in
                if case let .failed(error) = state { self?.listenerFailed(error) }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            listenerFailed(error)
        }
    }

    private func listenerFailed(_ error: Error) {
        listener?.cancel()
        listener = nil
        report(.failed("Port \(Wire.port) is not available: \(error.localizedDescription)"))
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.listener == nil else { return }
            self.report(.waiting)
            self.listen()
        }
    }

    private func accept(_ connection: NWConnection) {
        let client = ClientConnection(connection, queue: queue)
        let id = ObjectIdentifier(client)
        pending[id] = client
        client.onClose = { [weak self] in self?.pending[id] = nil }
        client.onMessage = { [weak self, weak client] message in
            guard let self, let client else { return }
            guard case let .hello(hello) = message else { return client.close() }
            self.begin(client, hello)
        }
        client.start()
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in self?.pending[id]?.close() }
    }

    private func begin(_ client: ClientConnection, _ hello: Hello) {
        guard hello.version == Wire.version else {
            return client.close(with: .badVersion, "Install the same version of Screen Hub on the phone and the Mac")
        }
        guard Self.constantTimeEqual(hello.token, token) else {
            return client.close(with: .badToken, "Choose “Open on Phone” in Screen Hub on the Mac to pair")
        }
        guard let sizing = DisplaySizing(screenWidth: hello.width, screenHeight: hello.height) else { return client.close() }

        active?.client.close(with: .replaced, "Another phone connected")

        let key = DisplayKey(device: hello.deviceName, sizing: sizing, hiDPI: hiDPI)
        guard let display = prepareDisplay(key, dpi: hello.densityDpi) else {
            report(.failed("macOS did not create a virtual display"))
            return client.close(with: .displayFailed, "macOS did not create a virtual display")
        }
        guard let session = StreamSession(client: client, display: display, sizing: sizing, hiDPI: hiDPI, queue: queue) else {
            releaseDisplayLater()
            report(.failed("The H.264 encoder did not start"))
            return client.close(with: .captureFailed, "The H.264 encoder did not start")
        }
        pending[ObjectIdentifier(client)] = nil
        active = (client, session)
        client.onMessage = { [weak session] in session?.handle($0) }
        client.onClose = { [weak self, weak session] in
            session?.stop()
            guard let self, self.active?.session === session else { return }
            self.active = nil
            self.releaseDisplayLater()
            self.report(.waiting)
        }
        session.onLatency = { [weak self] value in DispatchQueue.main.async { self?.onLatency?(value) } }
        session.start()
        report(.connected(device: hello.deviceName, width: sizing.pixelsWide, height: sizing.pixelsHigh))
    }

    private func prepareDisplay(_ key: DisplayKey, dpi: Int) -> SHVirtualDisplay? {
        displayRelease?.cancel()
        if let display, display.key == key { return display.display }
        // Remove the old display first, so that two never have the same serial number.
        display = nil
        let dpi = Double(min(max(dpi, 72), 1000))
        // FNV-1a: stable between launches, unlike Hasher.
        let serial = key.device.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        guard let created = SHVirtualDisplay(
            name: key.device, pixelsWide: UInt32(key.sizing.pixelsWide), pixelsHigh: UInt32(key.sizing.pixelsHigh),
            sizeInMillimeters: CGSize(width: Double(key.sizing.pixelsWide) / dpi * 25.4, height: Double(key.sizing.pixelsHigh) / dpi * 25.4),
            refreshRate: Double(StreamSession.fps), hiDPI: key.hiDPI, serialNumber: serial)
        else { return nil }
        display = (key, created)
        return created
    }

    private func releaseDisplayLater() {
        displayRelease?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.display = nil }
        displayRelease = work
        queue.asyncAfter(deadline: .now() + .seconds(Self.displayGracePeriod), execute: work)
    }

    private func report(_ status: HostStatus) {
        DispatchQueue.main.async { self.onStatus?(status) }
    }

    private static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let a = Array(a.utf8), b = Array(b.utf8)
        return a.count == b.count && zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
