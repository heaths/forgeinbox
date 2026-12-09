import Foundation
import Testing
@testable import GitLabKit

struct DeviceFlowTests {
    let webURL = URL(string: "https://gitlab.example.com/gitlab")!

    @Test func requestsCode() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.path == "/gitlab/oauth/authorize_device")
            #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self) == "client_id=abc&scope=api")
            let body = #"{"device_code":"dc","user_code":"0A44L90H","verification_uri":"https://gitlab.example.com/gitlab/oauth/device","verification_uri_complete":"https://gitlab.example.com/gitlab/oauth/device?user_code=0A44L90H","expires_in":300,"interval":5}"#
            return (.stub(request), Data(body.utf8))
        }

        let code = try await DeviceFlow(clientID: "abc", webURL: webURL, session: session).requestCode()

        #expect(code.userCode == "0A44L90H")
        #expect(code.verificationURLComplete?.query == "user_code=0A44L90H")
        #expect(code.expiresIn == .seconds(300))
        #expect(code.interval == .seconds(5))
    }

    @Test(arguments: [
        (400, #"{"error":"authorization_pending","error_description":"..."}"#, DeviceTokenResult.pending),
        (400, #"{"error":"slow_down"}"#, .slowDown(newInterval: .seconds(10))),
        (200, #"{"access_token":"glo_x","token_type":"Bearer","scope":"api","created_at":1}"#, .authorized(AccessToken("glo_x", scopes: ["api"]))),
    ])
    func exchangesCode(status: Int, body: String, expected: DeviceTokenResult) async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.path == "/gitlab/oauth/token")
            return (.stub(request, status: status), Data(body.utf8))
        }
        let flow = DeviceFlow(clientID: "abc", webURL: webURL, session: session)

        #expect(try await flow.exchange(Self.code) == expected)
    }

    @Test func throwsWhenDenied() async throws {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request, status: 400), Data(#"{"error":"access_denied"}"#.utf8))
        }
        let flow = DeviceFlow(clientID: "abc", webURL: webURL, session: session)

        await #expect {
            try await flow.exchange(Self.code)
        } throws: { error in
            guard case GitLabError.oauth(.accessDenied) = error else { return false }
            return true
        }
    }

    @Test func refreshesWithClientIDOnly() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.path == "/gitlab/oauth/token")
            #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self) == "client_id=abc&grant_type=refresh_token&refresh_token=r_old")
            let body = #"{"access_token":"a_new","token_type":"Bearer","expires_in":7200,"refresh_token":"r_new","scope":"api","created_at":1}"#
            return (.stub(request), Data(body.utf8))
        }
        let before = Date.now

        let token = try await DeviceFlow(clientID: "abc", webURL: webURL, session: session).refresh(AccessToken("a_old", refreshToken: "r_old"))

        #expect(token.value == "a_new")
        #expect(token.refreshToken == "r_new")
        let expiresAt = try #require(token.expiresAt)
        #expect(expiresAt >= before.addingTimeInterval(7200) && expiresAt <= Date.now.addingTimeInterval(7200))
    }

    @Test func refreshThrowsInvalidGrantWhenRefreshTokenWasUsed() async throws {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request, status: 400), Data(#"{"error":"invalid_grant","error_description":"The provided authorization grant is invalid."}"#.utf8))
        }
        let flow = DeviceFlow(clientID: "abc", webURL: webURL, session: session)

        await #expect {
            try await flow.refresh(AccessToken("a_old", refreshToken: "r_old"))
        } throws: { error in
            guard case GitLabError.oauth(.invalidGrant) = error else { return false }
            return true
        }
    }

    @Test func tokenDescriptionIsRedacted() {
        let description = String(describing: AccessToken("a_secret", refreshToken: "r_secret"))
        #expect(!description.contains("a_secret"))
        #expect(!description.contains("r_secret"))
    }

    static let code: DeviceCode = {
        let json = #"{"device_code":"dc","user_code":"U","verification_uri":"https://gitlab.example.com/oauth/device","expires_in":300,"interval":5}"#
        return try! JSONDecoder().decode(DeviceCode.self, from: Data(json.utf8))
    }()
}
