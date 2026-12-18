import Foundation
import Network
import os

/// Receives the browser's redirect at the end of an OAuth authorization code flow.
nonisolated protocol AuthorizationRedirectReceiving: Sendable {
    /// Starts listening and returns the redirect URI to send in the authorization request.
    func start() async throws -> URL

    /// Waits for the browser to arrive and returns the full redirect URL, with its query.
    ///
    /// Cancelling the calling task stops waiting.
    func waitForRedirect() async throws -> URL

    /// Stops listening. Safe to call more than once.
    func stop()
}

/// Listens on `127.0.0.1` at a port the system picks, per RFC 8252's loopback redirect.
///
/// Gitea and Forgejo match a registered `http://127.0.0.1/` redirect URI on any port. The
/// listener serves one redirect and then stops; requests without OAuth parameters, such as a
/// browser asking for a favicon, get `404`.
nonisolated final class LoopbackRedirectReceiver: AuthorizationRedirectReceiving, @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.heaths.ForgeInbox.LoopbackRedirectReceiver")

    // All mutable state is touched only on `queue`.
    private var listener: NWListener?
    private var port: UInt16?
    private var redirect: Result<URL, any Error>?
    private var waiter: CheckedContinuation<URL, any Error>?

    func start() async throws -> URL {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)

        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.listener = listener
                var resumed = false
                listener.stateUpdateHandler = { state in
                    guard !resumed else {
                        if case .failed(let error) = state { self.finish(.failure(error)) }
                        return
                    }
                    switch state {
                    case .ready:
                        resumed = true
                        let port = listener.port?.rawValue ?? 0
                        self.port = port
                        continuation.resume(returning: port)
                    case .failed(let error):
                        resumed = true
                        continuation.resume(throwing: error)
                    case .cancelled:
                        resumed = true
                        continuation.resume(throwing: CancellationError())
                    default:
                        break
                    }
                }
                // The cycle through the handler ends when finish() or stop() cancels the listener.
                listener.newConnectionHandler = { connection in
                    self.handle(connection)
                }
                listener.start(queue: self.queue)
            }
        }
        Logger.Network.auth.debug("Listening for the OAuth redirect on a loopback port")
        return URL(string: "http://127.0.0.1:\(port)/")!
    }

    func waitForRedirect() async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    if let redirect = self.redirect {
                        continuation.resume(with: redirect)
                    } else {
                        self.waiter = continuation
                    }
                }
            }
        } onCancel: {
            queue.async { self.finish(.failure(CancellationError())) }
        }
    }

    func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
        }
    }

    // MARK: - Connections

    /// Reads one request, answers it, and finishes if it carried the OAuth redirect.
    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(on: connection, buffer: Data())
    }

    private func receiveRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8))
            if headerEnd == nil, error == nil, !isComplete, buffer.count < 16_384 {
                self.receiveRequest(on: connection, buffer: buffer)
                return
            }
            self.respond(to: buffer, on: connection)
        }
    }

    private func respond(to request: Data, on connection: NWConnection) {
        let callback = port.flatMap { Self.callbackURL(fromRequest: request, port: $0) }
        let (status, body) = callback == nil
            ? ("404 Not Found", "")
            : ("200 OK", Self.successPage)
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n\(body)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
        if let callback {
            finish(.success(callback))
        }
    }

    /// Records the outcome, wakes the waiter and stops listening. Call on `queue`.
    private func finish(_ result: Result<URL, any Error>) {
        guard redirect == nil else { return }
        redirect = result
        waiter?.resume(with: result)
        waiter = nil
        listener?.cancel()
        listener = nil
    }

    /// The redirect URL in a request's first line, if it's a `GET` carrying OAuth parameters.
    ///
    /// For example, `GET /?code=abc&state=xyz HTTP/1.1` becomes `http://127.0.0.1:<port>/?code=abc&state=xyz`.
    static func callbackURL(fromRequest request: Data, port: UInt16) -> URL? {
        guard let line = String(decoding: request, as: UTF8.self).split(separator: "\r\n", maxSplits: 1).first else { return nil }
        let parts = line.split(separator: " ")
        guard parts.count == 3, parts[0] == "GET", parts[1].hasPrefix("/"),
              let url = URL(string: "http://127.0.0.1:\(port)\(parts[1])"),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              items.contains(where: { $0.name == "state" })
        else { return nil }
        return url
    }

    private static var successPage: String {
        let title = String(localized: "Forge Inbox")
        let message = String(localized: "You can close this tab and return to Forge Inbox.")
        return "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>\(title)</title></head><body style=\"font: -apple-system-body; font-family: -apple-system, sans-serif; text-align: center; margin-top: 20vh\"><p>\(message)</p></body></html>"
    }
}
