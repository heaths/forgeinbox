import Foundation

/// Errors thrown by GitHubKit.
public enum GitHubError: Error, Sendable {
    /// The response wasn't an HTTP response.
    case invalidResponse

    /// The token was missing, invalid or revoked (`401`).
    case unauthorized(ResponseMetadata)

    /// The request was rate-limited (`403` or `429` with no remaining requests).
    case rateLimited(ResponseMetadata)

    /// Any other unsuccessful status. `message` is GitHub's error message, when given.
    case unexpectedStatus(ResponseMetadata, message: String?)

    /// The device flow failed. See ``DeviceFlowError``.
    case deviceFlow(DeviceFlowError)
}

extension GitHubError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            String(localized: "GitHub returned an unexpected response.", bundle: .module)
        case .unauthorized:
            String(localized: "The GitHub token is invalid or was revoked.", bundle: .module)
        case .rateLimited:
            String(localized: "GitHub's rate limit was reached. Try again later.", bundle: .module)
        case .unexpectedStatus(let metadata, let message):
            message.map {
                String(localized: "GitHub returned \(metadata.statusCode): \($0)", bundle: .module,
                       comment: "An HTTP status code and GitHub's error message, e.g. \"GitHub returned 422: Validation Failed\".")
            } ?? String(localized: "GitHub returned status \(metadata.statusCode).", bundle: .module, comment: "The argument is an HTTP status code.")
        case .deviceFlow(let error):
            error.errorDescription
        }
    }
}

/// Terminal errors from the OAuth device flow.
public enum DeviceFlowError: String, Error, Sendable {
    /// The user code expired before the user authorized the app. Start over.
    case expiredToken = "expired_token"

    /// The user declined to authorize the app.
    case accessDenied = "access_denied"

    /// The device flow isn't enabled for this OAuth app.
    case deviceFlowDisabled = "device_flow_disabled"

    /// The client ID is wrong.
    case incorrectClientCredentials = "incorrect_client_credentials"

    /// The device code is wrong.
    case incorrectDeviceCode = "incorrect_device_code"

    /// The refresh token was already used, expired or was revoked. Sign in again.
    case badRefreshToken = "bad_refresh_token"

    /// The grant type is wrong. Indicates a bug in GitHubKit.
    case unsupportedGrantType = "unsupported_grant_type"

    /// GitHub returned an error this version doesn't know.
    case unknown
}

extension DeviceFlowError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .expiredToken: String(localized: "The code expired. Start sign-in again.", bundle: .module)
        case .accessDenied: String(localized: "Authorization was declined on GitHub.", bundle: .module)
        case .deviceFlowDisabled: String(localized: "Device flow isn't enabled for this OAuth app.", bundle: .module)
        case .incorrectClientCredentials: String(localized: "The OAuth app's client ID is wrong.", bundle: .module)
        case .incorrectDeviceCode: String(localized: "The device code is wrong. Start sign-in again.", bundle: .module)
        case .badRefreshToken: String(localized: "GitHub no longer accepts this sign-in. Sign in again.", bundle: .module)
        case .unsupportedGrantType: String(localized: "Sign-in failed because of an unsupported grant type.", bundle: .module)
        case .unknown: String(localized: "Sign-in failed for an unknown reason.", bundle: .module)
        }
    }
}
