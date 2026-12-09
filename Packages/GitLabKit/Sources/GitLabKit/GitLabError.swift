import Foundation

/// Errors thrown by GitLabKit.
public enum GitLabError: Error, Sendable {
    /// The response wasn't an HTTP response.
    case invalidResponse

    /// The token was missing, invalid, expired or revoked (`401`).
    case unauthorized(ResponseMetadata)

    /// The token lacks a scope the request needs (`403` with `insufficient_scope`).
    ///
    /// `scope` is the scope GitLab asked for, such as `api`, when given.
    case insufficientScope(ResponseMetadata, scope: String?)

    /// The request was rate-limited (`429`).
    case rateLimited(ResponseMetadata)

    /// Any other unsuccessful status. `message` is GitLab's error message, when given.
    case unexpectedStatus(ResponseMetadata, message: String?)

    /// Sign-in or token refresh failed. See ``OAuthError``.
    case oauth(OAuthError)
}

extension GitLabError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            String(localized: "GitLab returned an unexpected response.", bundle: .module)
        case .unauthorized:
            String(localized: "The GitLab token is invalid, expired or was revoked.", bundle: .module)
        case .insufficientScope(_, let scope?):
            String(localized: "The GitLab token needs the \(scope) scope.", bundle: .module,
                   comment: "The argument is a token scope, e.g. \"The GitLab token needs the api scope.\"")
        case .insufficientScope(_, nil):
            String(localized: "The GitLab token doesn't have the scope this needs.", bundle: .module)
        case .rateLimited:
            String(localized: "GitLab's rate limit was reached. Try again later.", bundle: .module)
        case .unexpectedStatus(let metadata, let message):
            message.map {
                String(localized: "GitLab returned \(metadata.statusCode): \($0)", bundle: .module,
                       comment: "An HTTP status code and GitLab's error message, e.g. \"GitLab returned 404: Not Found\".")
            } ?? String(localized: "GitLab returned status \(metadata.statusCode).", bundle: .module, comment: "The argument is an HTTP status code.")
        case .oauth(let error):
            error.errorDescription
        }
    }
}

/// Terminal errors from the OAuth device flow and token refresh.
public enum OAuthError: String, Error, Sendable {
    /// The user code expired before the user authorized the app. Start over.
    case expiredToken = "expired_token"

    /// The user declined to authorize the app.
    case accessDenied = "access_denied"

    /// The device code or refresh token was already used, expired or was revoked.
    case invalidGrant = "invalid_grant"

    /// The client ID is wrong, or the application is confidential.
    case invalidClient = "invalid_client"

    /// The application may not use this grant, for example because the device flow is off.
    case unauthorizedClient = "unauthorized_client"

    /// The application doesn't allow the requested scope.
    case invalidScope = "invalid_scope"

    /// The server doesn't support this grant, such as the device flow before GitLab 17.2.
    case unsupportedGrantType = "unsupported_grant_type"

    /// GitLab returned an error this version doesn't know.
    case unknown
}

extension OAuthError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .expiredToken: String(localized: "The code expired. Start sign-in again.", bundle: .module)
        case .accessDenied: String(localized: "Authorization was declined on GitLab.", bundle: .module)
        case .invalidGrant: String(localized: "GitLab no longer accepts this sign-in. Sign in again.", bundle: .module)
        case .invalidClient: String(localized: "The OAuth application ID is wrong, or the application is confidential.", bundle: .module)
        case .unauthorizedClient: String(localized: "This OAuth application can't use device sign-in.", bundle: .module)
        case .invalidScope: String(localized: "The OAuth application doesn't allow the api scope.", bundle: .module)
        case .unsupportedGrantType: String(localized: "This GitLab server doesn't support device sign-in. Use a personal access token.", bundle: .module)
        case .unknown: String(localized: "Sign-in failed for an unknown reason.", bundle: .module)
        }
    }
}
