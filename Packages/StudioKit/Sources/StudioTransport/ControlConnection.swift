//
//  ControlConnection.swift
//  StudioTransport
//
//  One TCP control connection: length-prefixed frames, plain-text handshake messages
//  only until the session cipher is installed, encrypted messages only afterwards.
//  Any protocol violation closes the connection. All state lives on `queue`.
//

import Foundation
import Network
import StudioProtocol
import StudioSecurity

public final class ControlConnection: @unchecked Sendable {
    public enum CloseReason: Error, Sendable, Equatable {
        case remoteClosed
        case protocolViolation(String)
        case network(String)
        case cancelled
    }

    let connection: NWConnection
    let queue: DispatchQueue
    private var decoder = ControlFrameDecoder()
    private var cipher: ControlChannelCipher?
    private var closed = false

    /// Delivered on `queue`.
    var onMessage: (@Sendable (ControlMessage) -> Void)?
    /// Delivered once on `queue`.
    var onClose: (@Sendable (CloseReason) -> Void)?
    var onReady: (@Sendable () -> Void)?

    init(connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    /// The peer's host, used to check that the UDP bind comes from the same machine.
    var remoteHost: NWEndpoint.Host? {
        if case let .hostPort(host, _) = connection.currentPath?.remoteEndpoint { return host }
        if case let .hostPort(host, _) = connection.endpoint { return host }
        return nil
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                onReady?()
                receive()
            case let .failed(error):
                close(.network(error.localizedDescription))
            case .cancelled:
                close(.cancelled)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    /// Switches the channel to encrypted mode. Must be called on `queue`.
    func installCipher(_ cipher: ControlChannelCipher) {
        dispatchPrecondition(condition: .onQueue(queue))
        self.cipher = cipher
    }

    /// Sends a message (encrypting it once the cipher is installed). Must be called on `queue`.
    func send(_ message: ControlMessage) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !closed else { return }
        do {
            var body = try message.jsonData()
            if cipher != nil {
                body = try cipher!.seal(body)
            } else if !message.isHandshake {
                throw CloseReason.protocolViolation("refusing to send \(message.type) unencrypted")
            }
            connection.send(content: try ControlFraming.frame(body), completion: .contentProcessed { [weak self] error in
                if let error { self?.close(.network(error.localizedDescription)) }
            })
        } catch {
            close(.protocolViolation("send failed: \(error)"))
        }
    }

    func cancel() {
        queue.async { self.close(.cancelled) }
    }

    // MARK: - Private

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, !closed else { return }
            if let data, !data.isEmpty { handle(data) }
            if let error { return close(.network(error.localizedDescription)) }
            if isComplete { return close(.remoteClosed) }
            if !closed { receive() }
        }
    }

    private func handle(_ chunk: Data) {
        do {
            for body in try decoder.append(chunk) {
                let message: ControlMessage
                if cipher != nil {
                    message = try ControlMessage(jsonData: try cipher!.open(body))
                } else {
                    message = try ControlMessage(jsonData: body)
                    guard message.isHandshake else { throw CloseReason.protocolViolation("unencrypted \(message.type)") }
                }
                onMessage?(message)
                if closed { return }
            }
        } catch {
            close(.protocolViolation("\(error)"))
        }
    }

    private func close(_ reason: CloseReason) {
        guard !closed else { return }
        closed = true
        Log.transport.info("control connection closed: \(String(describing: reason), privacy: .public)")
        connection.stateUpdateHandler = nil
        connection.cancel()
        let handler = onClose
        onClose = nil
        onMessage = nil
        handler?(reason)
    }
}
