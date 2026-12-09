import Foundation
import Testing
@testable import GitHubKit

struct DeviceFlowTests {
    @Test func requestsCode() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.path == "/login/device/code")
            #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self) == "client_id=abc&scope=notifications")
            let body = #"{"device_code":"dc","user_code":"WDJB-MJHT","verification_uri":"https://github.com/login/device","expires_in":900,"interval":5}"#
            return (.stub(request), Data(body.utf8))
        }

        let code = try await DeviceFlow(clientID: "abc", session: session).requestCode()

        #expect(code.userCode == "WDJB-MJHT")
        #expect(code.expiresIn == .seconds(900))
        #expect(code.interval == .seconds(5))
    }

    @Test(arguments: [
        (#"{"error":"authorization_pending"}"#, DeviceTokenResult.pending),
        (#"{"error":"slow_down","interval":10}"#, .slowDown(newInterval: .seconds(10))),
        (#"{"access_token":"gho_x","token_type":"bearer","scope":"notifications"}"#, .authorized(AccessToken("gho_x", scopes: ["notifications"]))),
    ])
    func exchangesCode(body: String, expected: DeviceTokenResult) async throws {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request), Data(body.utf8))
        }
        let flow = DeviceFlow(clientID: "abc", session: session)

        #expect(try await flow.exchange(Self.code) == expected)
    }

    @Test func throwsWhenDenied() async throws {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request), Data(#"{"error":"access_denied"}"#.utf8))
        }
        let flow = DeviceFlow(clientID: "abc", session: session)

        await #expect {
            try await flow.exchange(Self.code)
        } throws: { error in
            guard case GitHubError.deviceFlow(.accessDenied) = error else { return false }
            return true
        }
    }

    @Test func readsExpiringTokenFromExchange() async throws {
        let session = StubURLProtocol.makeSession { request in
            let body = #"{"access_token":"ghu_x","expires_in":28800,"refresh_token":"ghr_x","refresh_token_expires_in":15897600,"token_type":"bearer","scope":""}"#
            return (.stub(request), Data(body.utf8))
        }
        let before = Date.now

        guard case .authorized(let token) = try await DeviceFlow(clientID: "abc", session: session).exchange(Self.code) else {
            Issue.record("Expected a token")
            return
        }

        #expect(token.refreshToken == "ghr_x")
        let expiresAt = try #require(token.expiresAt)
        #expect(expiresAt >= before.addingTimeInterval(28800) && expiresAt <= Date.now.addingTimeInterval(28800))
        #expect(token.refreshTokenExpiresAt != nil)
    }

    @Test func refreshesWithClientIDOnly() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.path == "/login/oauth/access_token")
            #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self) == "client_id=abc&grant_type=refresh_token&refresh_token=ghr_old")
            let body = #"{"access_token":"ghu_new","expires_in":28800,"refresh_token":"ghr_new","refresh_token_expires_in":15897600,"token_type":"bearer","scope":""}"#
            return (.stub(request), Data(body.utf8))
        }

        let token = try await DeviceFlow(clientID: "abc", session: session).refresh(AccessToken("ghu_old", refreshToken: "ghr_old"))

        #expect(token.value == "ghu_new")
        #expect(token.refreshToken == "ghr_new")
    }

    @Test func refreshThrowsWhenRefreshTokenWasUsed() async throws {
        let session = StubURLProtocol.makeSession { request in
            // GitHub answers 200 with an error field.
            (.stub(request), Data(#"{"error":"bad_refresh_token","error_description":"The refresh token passed is incorrect or expired."}"#.utf8))
        }
        let flow = DeviceFlow(clientID: "abc", session: session)

        await #expect {
            try await flow.refresh(AccessToken("ghu_old", refreshToken: "ghr_old"))
        } throws: { error in
            guard case GitHubError.deviceFlow(.badRefreshToken) = error else { return false }
            return true
        }
    }

    @Test func tokenDescriptionIsRedacted() {
        let description = String(describing: AccessToken("gho_a", scopes: ["notifications"], refreshToken: "ghr_a"))
        #expect(!description.contains("gho_a"))
        #expect(!description.contains("ghr_a"))
    }

    static let code: DeviceCode = {
        let json = #"{"device_code":"dc","user_code":"U","verification_uri":"https://github.com/login/device","expires_in":900,"interval":5}"#
        return try! JSONDecoder().decode(DeviceCode.self, from: Data(json.utf8))
    }()
}
