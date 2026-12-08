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
        }
    }
}
