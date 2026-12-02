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

    @Test func tokenDescriptionIsRedacted() {
        #expect(!String(describing: AccessToken("gho_a", scopes: ["notifications"])).contains("gho_a"))
    }

    static let code: DeviceCode = {
        let json = #"{"device_code":"dc","user_code":"U","verification_uri":"https://github.com/login/device","expires_in":900,"interval":5}"#
        return try! JSONDecoder().decode(DeviceCode.self, from: Data(json.utf8))
    }()
}
