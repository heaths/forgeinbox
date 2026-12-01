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
            "GitHub returned an unexpected response."
        case .unauthorized:
            "The GitHub token is invalid or was revoked."
        case .rateLimited:
            "GitHub's rate limit was reached. Try again later."
        case .unexpectedStatus(let metadata, let message):
            message.map { "GitHub returned \(metadata.statusCode): \($0)" } ?? "GitHub returned status \(metadata.statusCode)."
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

    /// The grant type is wrong. Indicates a bug in GitHubKit.
    case unsupportedGrantType = "unsupported_grant_type"

    /// The refresh token is expired, already used or revoked. The user must sign in again.
    case badRefreshToken = "bad_refresh_token"

    /// GitHub returned an error this version doesn't know.
    case unknown
}

extension DeviceFlowError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .expiredToken: "The code expired. Start sign-in again."
        case .accessDenied: "Authorization was declined on GitHub."
        case .deviceFlowDisabled: "Device flow isn't enabled for this OAuth app."
        case .incorrectClientCredentials: "The OAuth app's client ID is wrong."
        case .incorrectDeviceCode: "The device code is wrong. Start sign-in again."
        case .unsupportedGrantType: "Sign-in failed because of an unsupported grant type."
        case .badRefreshToken: "The GitHub sign-in expired. Remove the account and add it again."
        case .unknown: "Sign-in failed for an unknown reason."
        }
    }
}
