import Foundation
import Network
import ScreenHubCore

/// One phone. Everything runs on `queue`.
final class ClientConnection {
    var onMessage: ((ClientMessage) -> Void)?
    var onClose: (() -> Void)?

    private let connection: NWConnection
    private let queue: DispatchQueue
    private var reader = FrameReader()
    private var closed = false

    init(_ connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.close()
            default: break
            }
        }
        connection.start(queue: queue)
        receive()
    }

    func send(_ message: HostMessage) {
        guard !closed else { return }
        connection.send(content: message.encoded(), completion: .contentProcessed { [weak self] error in
            if error != nil { self?.close() }
        })
    }

    func close(with code: HostErrorCode, _ message: String) {
        guard !closed else { return }
        connection.send(content: HostMessage.error(code, message).encoded(), completion: .contentProcessed { [connection] _ in
            connection.cancel()
        })
        finish()
    }

    func close() {
        guard !closed else { return }
        connection.cancel()
        finish()
    }

    private func finish() {
        closed = true
        let onClose = onClose
        self.onClose = nil
        onMessage = nil
        onClose?()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self, !self.closed else { return }
            do {
                if let data { self.reader.append(data) }
                while !self.closed, let payload = try self.reader.next() {
                    self.onMessage?(try ClientMessage(payload: payload))
                }
            } catch {
                return self.close()
            }
            if isComplete || error != nil { return self.close() }
            self.receive()
        }
    }
}
