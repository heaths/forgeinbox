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

    static let issuedAt = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func exchangeReadsExpiringTokenLifetimes() async throws {
        let session = StubURLProtocol.makeSession { request in
            let body = #"{"access_token":"gho_a","scope":"notifications","expires_in":28800,"refresh_token":"ghr_a","refresh_token_expires_in":15897600}"#
            return (.stub(request), Data(body.utf8))
        }
        let flow = DeviceFlow(clientID: "abc", session: session, now: { Self.issuedAt })

        guard case .authorized(let token) = try await flow.exchange(Self.code) else {
            Issue.record("Expected a token")
            return
        }

        #expect(token.expiresAt == Self.issuedAt.addingTimeInterval(28800))
        #expect(token.refreshToken == "ghr_a")
        #expect(token.refreshTokenExpiresAt == Self.issuedAt.addingTimeInterval(15_897_600))
        #expect(!token.isExpired(at: Self.issuedAt))
        #expect(token.isExpired(at: Self.issuedAt.addingTimeInterval(28800 - 60)))
    }

    @Test func refreshesWithoutClientSecret() async throws {
        let session = StubURLProtocol.makeSession { request in
            let form = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            #expect(form == "client_id=abc&grant_type=refresh_token&refresh_token=ghr_old")
            let body = #"{"access_token":"gho_new","scope":"","expires_in":28800,"refresh_token":"ghr_new","refresh_token_expires_in":15897600}"#
            return (.stub(request), Data(body.utf8))
        }
        let flow = DeviceFlow(clientID: "abc", session: session, now: { Self.issuedAt })
        let old = AccessToken("gho_old", scopes: ["notifications"], expiresAt: Self.issuedAt, refreshToken: "ghr_old")

        let new = try await flow.refresh(old)

        #expect(new.value == "gho_new")
        #expect(new.refreshToken == "ghr_new")
        // An empty scope in the response keeps the original scopes.
        #expect(new.scopes == ["notifications"])
    }

    @Test func throwsBadRefreshToken() async throws {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request), Data(#"{"error":"bad_refresh_token"}"#.utf8))
        }
        let flow = DeviceFlow(clientID: "abc", session: session)
        let old = AccessToken("gho_old", refreshToken: "ghr_used")

        await #expect {
            try await flow.refresh(old)
        } throws: { error in
            guard case GitHubError.deviceFlow(.badRefreshToken) = error else { return false }
            return true
        }
    }

    @Test func tokenRoundTripsThroughJSON() throws {
        let token = AccessToken("gho_a", scopes: ["notifications"], expiresAt: Self.issuedAt, refreshToken: "ghr_a")
        let decoded = try JSONDecoder().decode(AccessToken.self, from: JSONEncoder().encode(token))
        #expect(decoded == token)
        #expect(!String(describing: token).contains("gho_a"))
    }

    static let code: DeviceCode = {
        let json = #"{"device_code":"dc","user_code":"U","verification_uri":"https://github.com/login/device","expires_in":900,"interval":5}"#
        return try! JSONDecoder().decode(DeviceCode.self, from: Data(json.utf8))
    }()
}
