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

    /// Browser sign-in or an OAuth session's refresh failed. See ``OAuthError``.
    case oauth(OAuthError)
}

/// Errors from OAuth sign-in and refresh.
public enum OAuthError: String, Error, Sendable {
    /// The user declined to authorize the app.
    case accessDenied = "access_denied"

    /// The authorization code or refresh token was already used, expired or was revoked, or the
    /// session reached the longest the server allows.
    case invalidGrant = "invalid_grant"

    /// The server doesn't know the requested scopes, as with older PDS software.
    case invalidScope = "invalid_scope"

    /// The server has no usable ATProto OAuth support.
    case unsupportedServer = "unsupported_server"

    /// The browser came back with another `state` or issuer than expected, or without a code.
    case invalidCallback = "invalid_callback"

    /// The server returned an error this version doesn't know.
    case unknown
}

extension OAuthError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .accessDenied: String(localized: "Authorization was declined.", bundle: .module)
        case .invalidGrant: String(localized: "The server no longer accepts this sign-in. Sign in again.", bundle: .module)
        case .invalidScope, .unsupportedServer: String(localized: "This server doesn't support browser sign-in. Use an app password.", bundle: .module)
        case .invalidCallback: String(localized: "The browser returned an unexpected sign-in response. Try again.", bundle: .module)
        case .unknown: String(localized: "Sign-in failed for an unknown reason.", bundle: .module)
        }
    }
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
        case .oauth(let error):
            error.errorDescription
        }
    }
}
