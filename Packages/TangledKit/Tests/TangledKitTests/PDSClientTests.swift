import Foundation
import Testing
@testable import TangledKit

struct PDSClientTests {
    static let baseURL = URL(string: "https://pds.example.com")!
    static let did = "did:plc:wshs7t2adsemcrrd4snkeqli"
    let session = Session(did: did, accessToken: "access", refreshToken: "refresh")

    @Test func signsInWithAppPassword() async throws {
        let client = PDSClient(baseURL: Self.baseURL, session: StubURLProtocol.makeSession { request in
            #expect(request.url?.absoluteString == "https://pds.example.com/xrpc/com.atproto.server.createSession")
            #expect(request.jsonBody as? [String: String] == ["identifier": Self.did, "password": "app-pass"])
            return (.stub(request), Self.sessionBody(scope: "com.atproto.appPass"))
        })

        let session = try await client.createSession(did: Self.did, appPassword: "app-pass")

        #expect(session.refreshToken == "refresh")
        #expect(!"\(session)".contains("refresh"))
    }

    @Test func refusesMainPasswordAndEndsItsSession() async throws {
        let methods = Recorder<String>()
        let client = PDSClient(baseURL: Self.baseURL, session: StubURLProtocol.makeSession { request in
            methods.record(request.url!.lastPathComponent)
            return (.stub(request), Self.sessionBody(scope: "com.atproto.access"))
        })

        await #expect { try await client.createSession(did: Self.did, appPassword: "main") } throws: {
            guard case TangledError.mainPassword = $0 else { return false }
            return true
        }
        #expect(methods.values == ["com.atproto.server.createSession", "com.atproto.server.deleteSession"])
    }

    @Test func secondFactorMeansMainPassword() async throws {
        let client = PDSClient(baseURL: Self.baseURL, session: StubURLProtocol.makeSession { request in
            (.stub(request, status: 401), Data(#"{"error":"AuthFactorTokenRequired","message":"A sign in code has been sent"}"#.utf8))
        })

        await #expect { try await client.createSession(did: Self.did, appPassword: "main") } throws: {
            guard case TangledError.mainPassword = $0 else { return false }
            return true
        }
    }

    @Test(arguments: [(401, "AuthenticationRequired"), (400, "ExpiredToken"), (400, "InvalidToken")])
    func reportsRejectedCredentials(status: Int, error: String) async throws {
        let client = PDSClient(baseURL: Self.baseURL, session: StubURLProtocol.makeSession { request in
            (.stub(request, status: status), Data(#"{"error":"\#(error)","message":"no"}"#.utf8))
        })

        await #expect { try await client.refreshSession(session) } throws: {
            guard case TangledError.unauthorized = $0 else { return false }
            return true
        }
    }

    @Test func refreshesWithTheRefreshToken() async throws {
        let client = PDSClient(baseURL: Self.baseURL, session: StubURLProtocol.makeSession { request in
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer refresh")
            return (.stub(request), Self.sessionBody(scope: "com.atproto.appPass"))
        })

        _ = try await client.refreshSession(session)
    }

    @Test func requestsTokenForOneMethod() async throws {
        let client = PDSClient(baseURL: Self.baseURL, session: StubURLProtocol.makeSession { request in
            #expect(request.query("aud") == ["did:web:notifs.tangled.network#tangled_deliberi"])
            #expect(request.query("lxm") == ["org.tangled.temp.notification.updateSeen"])
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access")
            return (.stub(request), Data(#"{"token":"service"}"#.utf8))
        })

        let token = try await client.serviceToken(for: .updateSeen, authorizer: BearerAuthorizer(session))

        #expect(token.value == "service")
        #expect((1700...1800).contains(token.expiresAt.timeIntervalSinceNow))
        #expect(!"\(token)".contains("\"service\""))
    }

    @Test func neverFollowsRedirects() async throws {
        let requests = Recorder<URL>()
        let client = PDSClient(baseURL: Self.baseURL, session: RedirectingURLProtocol.makeSession(recorder: requests))

        await #expect(throws: (any Error).self) { try await client.createSession(did: Self.did, appPassword: "app-pass") }

        #expect(requests.values.map { $0.host() } == ["pds.example.com"])
    }

    /// A session body whose access token carries `scope`.
    static func sessionBody(scope: String) -> Data {
        let claims = Data(#"{"scope":"\#(scope)"}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        return Data(#"{"did":"\#(did)","handle":"tangled.org","accessJwt":"e30.\#(claims).sig","refreshJwt":"refresh"}"#.utf8)
    }
}

/// Answers every request with a redirect to another host, recording each URL requested.
final class RedirectingURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) private static var recorder: Recorder<URL>?

    static func makeSession(recorder: Recorder<URL>) -> URLSession {
        self.recorder = recorder
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RedirectingURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.recorder?.record(request.url!)
        guard request.url?.host() == "pds.example.com" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let target = URL(string: "https://evil.example.com/")!
        let response = HTTPURLResponse(url: request.url!, statusCode: 307, httpVersion: nil, headerFields: ["Location": target.absoluteString])!
        client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
