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

    /// GitHub returned an error this version doesn't know.
    case unknown
}
