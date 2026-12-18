import Foundation
import Testing
@testable import GiteaKit

struct AuthorizationCodeFlowTests {
    let webURL = URL(string: "https://codeberg.org")!
    let redirectURI = URL(string: "http://127.0.0.1:52123/")!

    @Test func codeChallengeMatchesRFC7636Example() {
        // RFC 7636, Appendix B.
        #expect(AuthorizationCodeFlow.codeChallenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
                == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func buildsAuthorizationURL() throws {
        let flow = AuthorizationCodeFlow(clientID: "client", webURL: webURL, session: .shared)

        let authorization = flow.makeAuthorization(redirectURI: redirectURI)

        let components = try #require(URLComponents(url: authorization.url, resolvingAgainstBaseURL: false))
        #expect(components.path == "/login/oauth/authorize")
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(query["client_id"] == "client")
        #expect(query["redirect_uri"] == "http://127.0.0.1:52123/")
        #expect(query["response_type"] == "code")
        #expect(query["scope"] == "read:notification write:notification read:user")
        #expect(query["state"] == authorization.state)
        #expect(query["code_challenge"] == AuthorizationCodeFlow.codeChallenge(for: authorization.codeVerifier))
        #expect(query["code_challenge_method"] == "S256")
        // 32 random bytes make a 43-character verifier, the minimum RFC 7636 allows.
        #expect(authorization.codeVerifier.count == 43)

        // Each attempt gets fresh secrets.
        #expect(flow.makeAuthorization(redirectURI: redirectURI).state != authorization.state)
    }

    @Test func exchangesCodeForToken() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.absoluteString == "https://codeberg.org/login/oauth/access_token")
            #expect(request.httpMethod == "POST")
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            #expect(body.contains("grant_type=authorization_code"))
            #expect(body.contains("code=the-code"))
            #expect(body.contains("client_id=client"))
            #expect(body.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A52123%2F"))
            #expect(body.contains("code_verifier="))
            #expect(!body.contains("client_secret"))
            return (.stub(request), Data(#"{"access_token":"gto_abc","token_type":"bearer","expires_in":3600,"refresh_token":"rt_1"}"#.utf8))
        }
        let flow = AuthorizationCodeFlow(clientID: "client", webURL: webURL, session: session)
        let authorization = flow.makeAuthorization(redirectURI: redirectURI)
        let callback = URL(string: "http://127.0.0.1:52123/?code=the-code&state=\(authorization.state)")!

        let before = Date.now
        let token = try await flow.exchange(callbackURL: callback, authorization: authorization)

        #expect(token.value == "gto_abc")
        #expect(token.refreshToken == "rt_1")
        let expiresAt = try #require(token.expiresAt)
        #expect(expiresAt >= before.addingTimeInterval(3600) && expiresAt <= Date.now.addingTimeInterval(3600))
    }

    @Test func rejectsMismatchedState() async throws {
        let session = StubURLProtocol.makeSession { request in
            Issue.record("No token request expected")
            return (.stub(request, status: 500), Data())
        }
        let flow = AuthorizationCodeFlow(clientID: "client", webURL: webURL, session: session)
        let authorization = flow.makeAuthorization(redirectURI: redirectURI)

        await #expect(throws: GiteaError.self) {
            _ = try await flow.exchange(callbackURL: URL(string: "http://127.0.0.1:52123/?code=x&state=forged")!, authorization: authorization)
        }
        do {
            _ = try await flow.exchange(callbackURL: URL(string: "http://127.0.0.1:52123/?error=access_denied&state=\(authorization.state)")!,
                                        authorization: authorization)
        } catch GiteaError.oauth(let error) {
            #expect(error == .accessDenied)
        }
    }

    @Test func refreshesWithClientIDOnly() async throws {
        let session = StubURLProtocol.makeSession { request in
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            #expect(body == "client_id=client&grant_type=refresh_token&refresh_token=rt_1")
            return (.stub(request), Data(#"{"access_token":"gto_new","expires_in":3600,"refresh_token":"rt_2"}"#.utf8))
        }
        let flow = AuthorizationCodeFlow(clientID: "client", webURL: webURL, session: session)

        let token = try await flow.refresh(AccessToken("gto_old", refreshToken: "rt_1"))

        #expect(token.value == "gto_new")
        #expect(token.refreshToken == "rt_2")
    }

    @Test func rejectedRefreshIsInvalidGrant() async throws {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request, status: 400), Data(#"{"error":"invalid_grant","error_description":"refresh token already used"}"#.utf8))
        }
        let flow = AuthorizationCodeFlow(clientID: "client", webURL: webURL, session: session)

        do {
            _ = try await flow.refresh(AccessToken("gto_old", refreshToken: "rt_1"))
            Issue.record("Expected an error")
        } catch GiteaError.oauth(let error) {
            #expect(error == .invalidGrant)
        }
    }

    @Test func formEncodingEscapesReservedCharacters() {
        let body = String(decoding: AuthorizationCodeFlow.formEncode(["b": "a+b&c=d", "a": "x y"]), as: UTF8.self)
        #expect(body == "a=x%20y&b=a%2Bb%26c%3Dd")
    }
}
