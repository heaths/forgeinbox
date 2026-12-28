import AuthenticationServices
import os

/// Signs in on a web page that returns to the app through a custom URL scheme.
///
/// The system opens the page in the user's default browser, or Safari if that can't do this, and
/// gives the redirect only to this app. The scheme needn't be registered.
enum WebAuthenticator {
    /// Opens `url` and waits for the browser to be redirected to `callbackScheme`.
    ///
    /// - Returns: The whole redirect URL.
    /// - Throws: `CancellationError` if the user closes the page or the task is cancelled.
    static func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        let attempt = Attempt()
        return try await withTaskCancellationHandler {
            try await attempt.start(url: url, callbackScheme: callbackScheme)
        } onCancel: {
            Task { @MainActor in attempt.cancel() }
        }
    }

    /// One sign-in, which keeps the system's session and finishes exactly once.
    private final class Attempt: NSObject, ASWebAuthenticationPresentationContextProviding {
        private var session: ASWebAuthenticationSession?
        private var continuation: CheckedContinuation<URL, any Error>?

        func start(url: URL, callbackScheme: String) async throws -> URL {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                // Sendable, since the system may call it on any thread.
                let session = ASWebAuthenticationSession(url: url, callback: .customScheme(callbackScheme)) { @Sendable url, error in
                    let result: Result<URL, any Error> = if let url {
                        .success(url)
                    } else if let error, (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin {
                        .failure(error)
                    } else {
                        .failure(CancellationError())
                    }
                    Task { @MainActor in self.finish(result) }
                }
                session.presentationContextProvider = self
                self.session = session
                if !session.start() { finish(.failure(ASWebAuthenticationSessionError(.presentationContextInvalid))) }
            }
        }

        func cancel() {
            session?.cancel()
            // The system doesn't promise to report a cancellation the app asked for.
            finish(.failure(CancellationError()))
        }

        private func finish(_ result: Result<URL, any Error>) {
            continuation?.resume(with: result)
            continuation = nil
            session = nil
        }

        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            #if os(macOS)
            NSApplication.shared.keyWindow ?? ASPresentationAnchor()
            #else
            ASPresentationAnchor()
            #endif
        }
    }
}
