import CryptoKit
import Foundation
import Testing
@testable import TangledKit

struct AuthorizationCodeFlowTests {
    static let did = "did:plc:wshs7t2adsemcrrd4snkeqli"
    static let identity = Identity(did: did, handle: Handle("alice.example.com"), pdsURL: URL(string: "https://pds.example.com")!)
    static let clientID = "https://app.example.com/oauth-client-metadata.json"

    static func flow(_ server: FakeAuthorizationServer) -> AuthorizationCodeFlow {
        AuthorizationCodeFlow(clientID: clientID, redirectURI: URL(string: "com.example.app:/callback")!, session: server.makeSession())
    }

    static func callback(_ authorization: Authorization, state: String? = nil, issuer: String? = "https://auth.example.com", result: String = "code=the%2Bcode") -> URL {
        let iss = issuer.map { "&iss=\($0)" } ?? ""
        return URL(string: "com.example.app:/callback?state=\(state ?? authorization.state)\(iss)&\(result)")!
    }

    static func isOAuth(_ expected: OAuthError) -> (any Error) -> Bool {
        { if case TangledError.oauth(expected) = $0 { true } else { false } }
    }

    // MARK: - Sign-in

    @Test func signsIn() async throws {
        let server = FakeAuthorizationServer()
        let flow = Self.flow(server)

        let authorization = try await flow.makeAuthorization(for: Self.identity)

        #expect(authorization.url.host() == "auth.example.com")
        let query = URLRequest(url: authorization.url)
        #expect(query.query("client_id") == [Self.clientID])
        #expect(query.query("request_uri") == ["urn:request:1"])
        #expect(!"\(authorization)".contains(authorization.codeVerifier))

        let session = try await flow.exchange(callbackURL: Self.callback(authorization), authorization: authorization)

        #expect(session.did == Self.did)
        #expect(session.accessToken == "access-1")
        #expect(session.scopes == AuthorizationCodeFlow.notificationScopes)
        #expect((3500...3600).contains(try #require(session.expiresAt).timeIntervalSinceNow))
        #expect(!"\(session)".contains("access-1"))

        let par = try #require(server.forms(for: "/par").last)
        #expect(par["scope"] == AuthorizationCodeFlow.notificationScopes.joined(separator: " "))
        #expect(par["login_hint"] == "alice.example.com")
        #expect(par["code_challenge_method"] == "S256")
        #expect(par["code_challenge"] == AuthorizationCodeFlow.codeChallenge(for: authorization.codeVerifier))
        #expect(par["redirect_uri"] == "com.example.app:/callback")

        let token = try #require(server.forms(for: "/token").last)
        #expect(token["code"] == "the+code")
        #expect(token["code_verifier"] == authorization.codeVerifier)

        // Only the first request had to be sent again: the token request already had the nonce.
        #expect(server.forms(for: "/par").count == 2)
        #expect(server.forms(for: "/token").count == 1)
    }

    @Test func eachSignInHasItsOwnSecrets() async throws {
        let flow = Self.flow(FakeAuthorizationServer())
        let first = try await flow.makeAuthorization(for: Self.identity)
        let second = try await flow.makeAuthorization(for: Self.identity)

        #expect(first.state != second.state)
        #expect(first.codeVerifier != second.codeVerifier)
        #expect(first.key != second.key)
    }

    @Test func rejectsRedirectsFromElsewhere() async throws {
        let server = FakeAuthorizationServer()
        let flow = Self.flow(server)
        let authorization = try await flow.makeAuthorization(for: Self.identity)

        for url in [
            Self.callback(authorization, state: "forged"),
            Self.callback(authorization, state: "forged", result: "error=access_denied"),
            Self.callback(authorization, issuer: "https://evil.example.com"),
            Self.callback(authorization, issuer: nil),
            Self.callback(authorization, result: "code="),
        ] {
            await #expect { try await flow.exchange(callbackURL: url, authorization: authorization) } throws: { Self.isOAuth(.invalidCallback)($0) }
        }
        #expect(server.forms(for: "/token").isEmpty)
    }

    @Test(arguments: [("access_denied", OAuthError.accessDenied), ("something_new", .unknown)])
    func reportsErrorsInTheRedirect(error: String, expected: OAuthError) async throws {
        let flow = Self.flow(FakeAuthorizationServer())
        let authorization = try await flow.makeAuthorization(for: Self.identity)

        await #expect { try await flow.exchange(callbackURL: Self.callback(authorization, result: "error=\(error)"), authorization: authorization) } throws: { Self.isOAuth(expected)($0) }
    }

    @Test(arguments: [
        ["sub": "did:plc:aaaaaaaaaaaaaaaaaaaaaaaa"],
        ["scope": "rpc:something"],
        ["token_type": "Bearer"],
    ])
    func rejectsTokensThatBreakTheSpec(overrides: [String: String]) async throws {
        let flow = Self.flow(FakeAuthorizationServer(tokenOverrides: overrides))
        let authorization = try await flow.makeAuthorization(for: Self.identity)

        await #expect { try await flow.exchange(callbackURL: Self.callback(authorization), authorization: authorization) } throws: {
            if case TangledError.invalidResponse = $0 { true } else { false }
        }
    }

    // MARK: - Discovery

    @Test func reportsServersWithoutOAuth() async throws {
        let flow = AuthorizationCodeFlow(clientID: Self.clientID, redirectURI: URL(string: "com.example.app:/callback")!,
                                         session: StubURLProtocol.makeSession { (.stub($0, status: 404), Data()) })

        await #expect { try await flow.makeAuthorization(for: Self.identity) } throws: { Self.isOAuth(.unsupportedServer)($0) }
    }

    @Test(arguments: [
        ["issuer": "https://other.example.com"],
        ["token_endpoint": "http://auth.example.com/token"],
    ])
    func rejectsUntrustworthyMetadata(overrides: [String: String]) async throws {
        let server = FakeAuthorizationServer(metadataOverrides: overrides)

        await #expect { try await Self.flow(server).makeAuthorization(for: Self.identity) } throws: {
            if case TangledError.invalidResponse = $0 { true } else { false }
        }
        #expect(server.forms(for: "/par").isEmpty)
    }

    @Test(arguments: ["http://auth.example.com", "https://auth.example.com/path", "https://user@auth.example.com", "https://auth.example.com?a=b", "auth.example.com"])
    func issuersMustBeOrigins(issuer: String) {
        #expect(AuthorizationServer.issuerURL(issuer) == nil)
    }

    // MARK: - Sessions

    @Test func refreshes() async throws {
        let server = FakeAuthorizationServer()
        let flow = Self.flow(server)
        let session = Self.session()

        let refreshed = try await flow.refresh(session)

        #expect(refreshed.accessToken == "access-1")
        #expect(refreshed.refreshToken == "refresh-1")
        #expect(refreshed.key == session.key)
        #expect(server.forms(for: "/token").last?["refresh_token"] == "old-refresh")
    }

    @Test func reportsEndedSessions() async throws {
        let server = FakeAuthorizationServer(tokenError: (400, "invalid_grant"))

        await #expect { try await Self.flow(server).refresh(Self.session()) } throws: { Self.isOAuth(.invalidGrant)($0) }
        await #expect { try await Self.flow(server).refresh(Self.session(refreshToken: nil)) } throws: { Self.isOAuth(.invalidGrant)($0) }
    }

    @Test func serverTroubleDoesNotEndTheSession() async throws {
        let server = FakeAuthorizationServer(tokenError: (503, "invalid_grant"))

        await #expect { try await Self.flow(server).refresh(Self.session()) } throws: {
            if case TangledError.unexpectedStatus(let metadata, _) = $0 { metadata.statusCode == 503 } else { false }
        }
    }

    @Test func revokes() async throws {
        let server = FakeAuthorizationServer()

        try await Self.flow(server).revoke(Self.session())

        #expect(server.forms(for: "/revoke").last?["token"] == "old-refresh")
    }

    @Test func sessionsSurviveStorage() throws {
        let session = Self.session()
        #expect(try JSONDecoder().decode(OAuthSession.self, from: JSONEncoder().encode(session)) == session)
    }

    static func session(refreshToken: String? = "old-refresh") -> OAuthSession {
        OAuthSession(did: did, issuer: URL(string: "https://auth.example.com")!, accessToken: "old-access", refreshToken: refreshToken,
                     expiresAt: Date(timeIntervalSince1970: 1_800_000_000), scopes: ["atproto"], key: DPoPKey())
    }

    // MARK: - Published client metadata

    /// The document servers fetch from forgeinbox.heaths.dev must allow what the app asks for.
    @Test func publishedMetadataMatches() throws {
        struct Metadata: Decodable {
            let client_id: URL
            let redirect_uris: [URL]
            let scope: String
            let application_type: String
            let token_endpoint_auth_method: String
            let dpop_bound_access_tokens: Bool
        }
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../..").standardized
        let metadata = try JSONDecoder().decode(Metadata.self, from: Data(contentsOf: root.appending(path: "docs/oauth-client-metadata.json")))
        let host = try String(contentsOf: root.appending(path: "docs/CNAME"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)

        #expect(metadata.client_id.absoluteString == "https://\(host)/oauth-client-metadata.json")
        #expect(metadata.redirect_uris.map(\.scheme) == [host.split(separator: ".").reversed().joined(separator: ".")])
        #expect(metadata.scope.split(separator: " ").map(String.init) == AuthorizationCodeFlow.notificationScopes)
        #expect(metadata.application_type == "native")
        #expect(metadata.token_endpoint_auth_method == "none")
        #expect(metadata.dpop_bound_access_tokens)
    }
}

struct DPoPTests {
    static let url = URL(string: "https://pds.example.com/xrpc/method?aud=a%23b#fragment")!

    @Test func proofIsSignedAndCoversTheRequest() throws {
        let proof = try Proof(DPoPKey().proof(method: "GET", url: Self.url, nonce: "n", accessToken: "token", now: Date(timeIntervalSince1970: 1000)))

        #expect(proof.isValid)
        #expect(proof.header["typ"] as? String == "dpop+jwt")
        #expect(proof.header["alg"] as? String == "ES256")
        #expect((proof.header["jwk"] as? [String: String])?.keys.sorted() == ["crv", "kty", "x", "y"])
        #expect(proof.claims["htm"] as? String == "GET")
        #expect(proof.claims["htu"] as? String == "https://pds.example.com/xrpc/method")
        #expect(proof.claims["iat"] as? Int == 1000)
        #expect(proof.claims["nonce"] as? String == "n")
        #expect(proof.claims["ath"] as? String == Data(SHA256.hash(data: Data("token".utf8))).base64URLEncodedString())
    }

    @Test func everyProofIsUnique() throws {
        let key = DPoPKey()
        let ids = try (0..<2).map { _ in try Proof(key.proof(method: "GET", url: Self.url, nonce: nil, accessToken: nil)).claims["jti"] as? String }
        #expect(ids[0] != ids[1])
    }

    @Test func keysAreRestoredAndRedacted() throws {
        let key = DPoPKey()
        #expect(try DPoPKey(rawRepresentation: key.rawRepresentation) == key)
        #expect("\(key)" == "DPoPKey(<redacted>)")
    }

    /// PDSes may name the error only in the header.
    @Test func getsServiceTokenAfterNonceRetry() async throws {
        let proofs = Recorder<Proof>()
        let client = PDSClient(baseURL: URL(string: "https://pds.example.com")!, session: StubURLProtocol.makeSession { request in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "DPoP old-access")
            let proof = try Proof(request.value(forHTTPHeaderField: "DPoP")!)
            proofs.record(proof)
            guard proof.claims["nonce"] as? String == "fresh" else {
                return (.stub(request, status: 401, headers: ["DPoP-Nonce": "fresh", "WWW-Authenticate": #"DPoP error="use_dpop_nonce""#]), Data())
            }
            return (.stub(request), Data(#"{"token":"service"}"#.utf8))
        })
        let authorizer = DPoPAuthorizer(AuthorizationCodeFlowTests.session(), nonces: DPoPNonces())

        #expect(try await client.serviceToken(for: .listNotifications, authorizer: authorizer).value == "service")
        #expect(try await client.serviceToken(for: .updateSeen, authorizer: authorizer).value == "service")

        #expect(proofs.values.count == 3)
        #expect(proofs.values.map(\.isValid) == [true, true, true])
    }

    @Test func retriesOnlyOnce() async throws {
        let requests = Recorder<URL>()
        let client = PDSClient(baseURL: URL(string: "https://pds.example.com")!, session: StubURLProtocol.makeSession { request in
            requests.record(request.url!)
            return (.stub(request, status: 401, headers: ["DPoP-Nonce": UUID().uuidString]), Data(#"{"error":"use_dpop_nonce"}"#.utf8))
        })

        await #expect { try await client.serviceToken(for: .listNotifications, authorizer: DPoPAuthorizer(AuthorizationCodeFlowTests.session(), nonces: DPoPNonces())) } throws: {
            if case TangledError.unauthorized = $0 { true } else { false }
        }
        #expect(requests.values.count == 2)
    }

    @Test func noncesBelongToOneServer() {
        let nonces = DPoPNonces()
        nonces[URL(string: "https://pds.example.com/a")] = "pds"

        #expect(nonces[URL(string: "https://PDS.example.com:443/b")] == "pds")
        #expect(nonces[URL(string: "https://auth.example.com/a")] == nil)
    }

    @Test func scopesNameOneMethodOfOneService() {
        #expect(NotificationMethod.updateSeen.scope
            == "rpc:org.tangled.temp.notification.updateSeen?aud=did:web:notifs.tangled.network%23tangled_deliberi")
    }
}

// MARK: - Support

/// A decoded DPoP proof.
struct Proof: @unchecked Sendable {
    let header: [String: Any]
    let claims: [String: Any]
    /// Whether the signature matches the key in the header.
    let isValid: Bool

    init(_ jwt: String) throws {
        let parts = jwt.split(separator: ".").map(String.init)
        try #require(parts.count == 3)
        header = try #require(JSONSerialization.jsonObject(with: Self.decode(parts[0])) as? [String: Any])
        claims = try #require(JSONSerialization.jsonObject(with: Self.decode(parts[1])) as? [String: Any])
        let jwk = try #require(header["jwk"] as? [String: String])
        let key = try P256.Signing.PublicKey(rawRepresentation: Self.decode(jwk["x"] ?? "") + Self.decode(jwk["y"] ?? ""))
        isValid = key.isValidSignature(try .init(rawRepresentation: Self.decode(parts[2])), for: Data("\(parts[0]).\(parts[1])".utf8))
    }

    private static func decode(_ text: String) throws -> Data {
        let base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return try #require(Data(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4)))
    }
}

/// A PDS and its authorization server, which demands its nonce like real ones do.
final class FakeAuthorizationServer: Sendable {
    private let metadataOverrides: [String: String]
    private let tokenOverrides: [String: String]
    private let tokenError: (status: Int, code: String)?
    private let posts = Recorder<(path: String, form: [String: String])>()

    init(metadataOverrides: [String: String] = [:], tokenOverrides: [String: String] = [:], tokenError: (Int, String)? = nil) {
        self.metadataOverrides = metadataOverrides
        self.tokenOverrides = tokenOverrides
        self.tokenError = tokenError
    }

    /// The forms posted to `path`, including those refused for a missing nonce.
    func forms(for path: String) -> [[String: String]] { posts.values.filter { $0.path == path }.map(\.form) }

    func makeSession() -> URLSession {
        StubURLProtocol.makeSession { [self] in try respond(to: $0) }
    }

    private func respond(to request: URLRequest) throws -> (HTTPURLResponse, Data) {
        let url = request.url!
        switch (url.host(), url.path()) {
        case ("pds.example.com", "/.well-known/oauth-protected-resource"):
            return (.stub(request), try json(["authorization_servers": ["https://auth.example.com"]]))
        case ("auth.example.com", "/.well-known/oauth-authorization-server"):
            let metadata = [
                "issuer": "https://auth.example.com",
                "authorization_endpoint": "https://auth.example.com/authorize",
                "token_endpoint": "https://auth.example.com/token",
                "pushed_authorization_request_endpoint": "https://auth.example.com/par",
                "revocation_endpoint": "https://auth.example.com/revoke",
            ].merging(metadataOverrides) { $1 }
            return (.stub(request), try json(metadata))
        case ("auth.example.com", let path):
            var form = URLComponents()
            form.percentEncodedQuery = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            posts.record((path, Dictionary(uniqueKeysWithValues: (form.queryItems ?? []).map { ($0.name, $0.value ?? "") })))
            return try answerPost(to: path, request)
        default:
            return (.stub(request, status: 404), Data())
        }
    }

    private func answerPost(to path: String, _ request: URLRequest) throws -> (HTTPURLResponse, Data) {
        let headers = ["DPoP-Nonce": "nonce"]
        let proof = try Proof(request.value(forHTTPHeaderField: "DPoP") ?? "")
        guard proof.isValid, proof.claims["nonce"] as? String == "nonce" else {
            return (.stub(request, status: 400, headers: headers), try json(["error": "use_dpop_nonce"]))
        }
        switch path {
        case "/par":
            return (.stub(request, status: 201, headers: headers), try json(["request_uri": "urn:request:1", "expires_in": 299]))
        case "/token":
            if let tokenError { return (.stub(request, status: tokenError.status, headers: headers), try json(["error": tokenError.code])) }
            var body: [String: Any] = [
                "access_token": "access-1", "refresh_token": "refresh-1", "token_type": "DPoP", "expires_in": 3599,
                "sub": AuthorizationCodeFlowTests.did, "scope": AuthorizationCodeFlow.notificationScopes.joined(separator: " "),
            ]
            body.merge(tokenOverrides) { $1 }
            return (.stub(request, headers: headers), try json(body))
        default:
            return (.stub(request, headers: headers), Data())
        }
    }

    private func json(_ object: Any) throws -> Data { try JSONSerialization.data(withJSONObject: object) }
}
