import Foundation

/// Errors thrown by TangledKit.
public enum TangledError: Error, Sendable {
    /// The response wasn't an HTTP response, or its content wasn't what was expected.
    case invalidResponse

    /// No account has this handle, or its records don't agree on who it belongs to.
    case accountNotFound

    /// The PDS rejected the app password or session.
    case unauthorized(ResponseMetadata)

    /// The password was the account's main password. Only app passwords are accepted.
    case mainPassword

    /// A Tangled service rejected the service token (`401` or `403`).
    case forbidden(ResponseMetadata, message: String?)

    /// The request was rate-limited (`429`).
    case rateLimited(ResponseMetadata)

    /// Any other unsuccessful status. `message` is the server's error message, when given.
    case unexpectedStatus(ResponseMetadata, message: String?)
}

extension TangledError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            String(localized: "The server returned an unexpected response.", bundle: .module)
        case .accountNotFound:
            String(localized: "No account found for that handle.", bundle: .module)
        case .unauthorized:
            String(localized: "The app password is wrong or was revoked.", bundle: .module)
        case .mainPassword:
            String(localized: "That's your main password. Use an app password instead.", bundle: .module)
        case .rateLimited:
            String(localized: "The server's rate limit was reached. Try again later.", bundle: .module)
        case .forbidden(let metadata, let message), .unexpectedStatus(let metadata, let message):
            message.map {
                String(localized: "The server returned \(metadata.statusCode): \($0)", bundle: .module,
                       comment: "An HTTP status code and the server's error message, e.g. \"The server returned 404: Not Found\".")
            } ?? String(localized: "The server returned status \(metadata.statusCode).", bundle: .module, comment: "The argument is an HTTP status code.")
        }
    }
}
