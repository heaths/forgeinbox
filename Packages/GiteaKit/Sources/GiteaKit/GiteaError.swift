import Foundation

/// Errors thrown by GiteaKit.
///
/// Messages say "the server" rather than a product name, since one Kit serves Gitea, Forgejo
/// and Codeberg.
public enum GiteaError: Error, Sendable {
    /// The response wasn't an HTTP response, or its body couldn't be read.
    case invalidResponse

    /// The token was missing, invalid, expired or revoked (`401`).
    case unauthorized(ResponseMetadata)

    /// The token isn't allowed to do this (`403`), often because it lacks a scope.
    ///
    /// `message` is the server's explanation, such as which scope is required.
    case forbidden(ResponseMetadata, message: String?)

    /// The request was rate-limited (`429`).
    case rateLimited(ResponseMetadata)

    /// Any other unsuccessful status. `message` is the server's error message, when given.
    case unexpectedStatus(ResponseMetadata, message: String?)

    /// Sign-in or token refresh failed. See ``OAuthError``.
    ///
    /// `message` is the server's explanation, such as "token was already used", when given.
    case oauth(OAuthError, message: String? = nil)
}

extension GiteaError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            String(localized: "The server returned an unexpected response.", bundle: .module)
        case .unauthorized:
            String(localized: "The token is invalid, expired or was revoked.", bundle: .module)
        case .forbidden(_, let message?):
            String(localized: "The token isn't allowed to do this: \(message)", bundle: .module,
                   comment: "The argument is the server's explanation, e.g. \"token does not have at least one of required scope(s): [write:notification]\".")
        case .forbidden(_, nil):
            String(localized: "The token isn't allowed to do this. It may be missing a scope.", bundle: .module)
        case .rateLimited:
            String(localized: "The server's rate limit was reached. Try again later.", bundle: .module)
        case .unexpectedStatus(let metadata, let message):
            message.map {
                String(localized: "The server returned \(metadata.statusCode): \($0)", bundle: .module,
                       comment: "An HTTP status code and the server's error message, e.g. \"The server returned 404: Not Found\".")
            } ?? String(localized: "The server returned status \(metadata.statusCode).", bundle: .module, comment: "The argument is an HTTP status code.")
        case .oauth(let error, _):
            error.errorDescription
        }
    }
}

/// Errors from the OAuth authorization code flow and token refresh.
public enum OAuthError: String, Error, Sendable {
    /// The user declined to authorize the app.
    case accessDenied = "access_denied"

    /// The authorization code or refresh token was already used, expired or was revoked.
    case invalidGrant = "invalid_grant"

    /// The client ID is wrong, or the application is confidential and needs a secret.
    case invalidClient = "invalid_client"

    /// The application may not use this grant.
    ///
    /// Servers also send this for unusable refresh tokens, which
    /// ``AuthorizationCodeFlow/refresh(_:)`` reports as ``invalidGrant``.
    case unauthorizedClient = "unauthorized_client"

    /// The request was malformed, for example a redirect URI the application doesn't allow.
    case invalidRequest = "invalid_request"

    /// The application doesn't allow the requested scope.
    case invalidScope = "invalid_scope"

    /// The server doesn't support this grant.
    case unsupportedGrantType = "unsupported_grant_type"

    /// The browser came back with a different `state` than was sent, or without a code.
    case invalidCallback = "invalid_callback"

    /// The server returned an error this version doesn't know.
    case unknown
}

extension OAuthError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .accessDenied: String(localized: "Authorization was declined.", bundle: .module)
        case .invalidGrant: String(localized: "The server no longer accepts this sign-in. Sign in again.", bundle: .module)
        case .invalidClient: String(localized: "The OAuth application's client ID is wrong, or the application is confidential.", bundle: .module)
        case .unauthorizedClient: String(localized: "This OAuth application can't sign in this way.", bundle: .module)
        case .invalidRequest: String(localized: "The server rejected the sign-in request. Check that the OAuth application allows the redirect URI http://127.0.0.1/.", bundle: .module)
        case .invalidScope: String(localized: "The OAuth application doesn't allow the requested scopes.", bundle: .module)
        case .unsupportedGrantType: String(localized: "This server doesn't support browser sign-in. Use an access token.", bundle: .module)
        case .invalidCallback: String(localized: "The browser returned an unexpected sign-in response. Try again.", bundle: .module)
        case .unknown: String(localized: "Sign-in failed for an unknown reason.", bundle: .module)
        }
    }
}
