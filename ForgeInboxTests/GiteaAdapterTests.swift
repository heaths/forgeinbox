import Foundation
import GiteaKit
import Testing
@testable import ForgeInbox

struct GiteaAdapterTests {
    let accountID = UUID()
    let webURL = URL(string: "https://codeberg.org")!

    @Test func mapsMergedPullRequest() throws {
        let thread = try Self.thread(type: "Pull", state: "merged")

        let item = GiteaAdapter.makeItem(from: thread, accountID: accountID, webURL: webURL)

        #expect(item.id == "\(accountID.uuidString):301")
        #expect(item.repositoryHost == "codeberg.org")
        #expect(item.repositoryFullName == "forgejo/forgejo")
        #expect(item.number == 42)
        #expect(item.title == "Add a notifications endpoint")
        #expect(item.kind == .pullRequest)
        #expect(item.state == .merged)
        #expect(item.reason == nil)
        #expect(item.avatarURLs.map(\.absoluteString) == ["https://codeberg.org/avatars/abc?size=40"])
        #expect(item.webURL.absoluteString == "https://codeberg.org/forgejo/forgejo/pulls/42")
        #expect(item.unread)
        #expect(!item.isPrivate)
    }

    @Test(arguments: [
        ("Issue", "open", ItemKind.issue, ItemState.open),
        ("Issue", "closed", .issue, .closed),
        ("Pull", "closed", .pullRequest, .closed),
        ("Commit", "", .commit, .unknown),
        ("Repository", "", .other, .unknown),
    ])
    func mapsKindAndState(type: String, state: String, kind: ItemKind, expected: ItemState) throws {
        let item = GiteaAdapter.makeItem(from: try Self.thread(type: type, state: state), accountID: accountID, webURL: webURL)

        #expect(item.kind == kind)
        #expect(item.state == expected)
    }

    @Test(arguments: [
        ("https://codeberg.org/avatars/abc", "https://codeberg.org/avatars/abc?size=40"),
        ("https://secure.gravatar.com/avatar/abc?d=identicon", "https://secure.gravatar.com/avatar/abc?d=identicon&s=40"),
    ])
    func sizesAvatarURL(url: String, expected: String) throws {
        #expect(GiteaAdapter.sizedAvatarURL(try #require(URL(string: url))).absoluteString == expected)
    }

    @Test func revokedTokensNeedSignIn() {
        let response = HTTPURLResponse(url: webURL, statusCode: 401, httpVersion: nil, headerFields: ["Retry-After": "5"])!
        let error = GiteaError.unauthorized(ResponseMetadata(response: response))

        #expect(error.requiresSignIn)
        #expect(error.retryAfter == .seconds(5))
        #expect(GiteaError.oauth(.invalidGrant).requiresSignIn)
        #expect(GiteaError.oauth(.invalidGrant, message: "token was already used").requiresSignIn)
        #expect(!GiteaError.rateLimited(ResponseMetadata(response: response)).requiresSignIn)
    }

    static func thread(type: String, state: String) throws -> NotificationThread {
        let json = """
        {
          "id": 301,
          "repository": {
            "id": 1, "name": "forgejo", "full_name": "forgejo/forgejo", "private": false,
            "html_url": "https://codeberg.org/forgejo/forgejo",
            "owner": { "id": 10, "login": "forgejo", "avatar_url": "https://codeberg.org/avatars/abc" }
          },
          "subject": {
            "title": "Add a notifications endpoint", "type": "\(type)", "state": "\(state)",
            "url": "https://codeberg.org/api/v1/repos/forgejo/forgejo/issues/42",
            "html_url": "https://codeberg.org/forgejo/forgejo/pulls/42"
          },
          "unread": true, "pinned": false, "updated_at": "2026-12-01T10:00:00+01:00"
        }
        """
        return try GiteaClient.decoder.decode(NotificationThread.self, from: Data(json.utf8))
    }
}

struct LoopbackRedirectReceiverTests {
    @Test func parsesOnlyRedirectsWithState() {
        let request = Data("GET /?code=abc&state=xyz HTTP/1.1\r\nHost: 127.0.0.1:5000\r\n\r\n".utf8)
        #expect(LoopbackRedirectReceiver.callbackURL(fromRequest: request, port: 5000)?.absoluteString
                == "http://127.0.0.1:5000/?code=abc&state=xyz")

        #expect(LoopbackRedirectReceiver.callbackURL(fromRequest: Data("GET /favicon.ico HTTP/1.1\r\n\r\n".utf8), port: 5000) == nil)
        #expect(LoopbackRedirectReceiver.callbackURL(fromRequest: Data("POST /?state=x HTTP/1.1\r\n\r\n".utf8), port: 5000) == nil)
    }

    @Test func receivesTheBrowsersRedirect() async throws {
        let receiver = LoopbackRedirectReceiver()
        let redirectURI = try await receiver.start()
        #expect(redirectURI.host() == "127.0.0.1")
        #expect(redirectURI.port != nil)

        // A stray request first, as browsers make for favicons.
        let favicon = try await URLSession.shared.data(from: redirectURI.appending(path: "favicon.ico"))
        #expect((favicon.1 as? HTTPURLResponse)?.statusCode == 404)

        var components = URLComponents(url: redirectURI, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "code", value: "abc"), URLQueryItem(name: "state", value: "xyz")]
        let (_, response) = try await URLSession.shared.data(from: components.url!)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)

        let callback = try await receiver.waitForRedirect()
        #expect(callback.query() == "code=abc&state=xyz")
        receiver.stop()
    }

    @Test func cancellingStopsWaiting() async throws {
        let receiver = LoopbackRedirectReceiver()
        _ = try await receiver.start()
        let wait = Task { try await receiver.waitForRedirect() }

        wait.cancel()

        await #expect(throws: CancellationError.self) { try await wait.value }
    }
}
