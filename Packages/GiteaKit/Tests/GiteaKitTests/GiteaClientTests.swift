import Foundation
import Testing
@testable import GiteaKit

struct GiteaClientTests {
    let token = AccessToken("test-token")
    let baseURL = URL(string: "https://codeberg.org/api/v1")!

    @Test func listsNotificationsAndReadsMetadata() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.path == "/api/v1/notifications")
            #expect(request.url?.query == "limit=50")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
            #expect(request.value(forHTTPHeaderField: "If-None-Match") == nil)

            return (.stub(request, headers: [
                "Date": "Tue, 01 Dec 2026 10:05:00 GMT",
                "Link": #"<https://codeberg.org/api/v1/notifications?limit=50&page=2>; rel="next",<https://codeberg.org/api/v1/notifications?limit=50&page=2>; rel="last""#,
                "X-Total-Count": "53",
            ]), try .fixture("notifications"))
        }

        let response = try await GiteaClient(baseURL: baseURL, session: session).notifications(token: token, options: .init(limit: 50))

        guard case .modified(let threads) = response.content else {
            Issue.record("Expected content")
            return
        }
        #expect(threads.map(\.id) == [301, 300, 299])

        let pull = threads[0]
        #expect(pull.repository.fullName == "forgejo/forgejo")
        #expect(pull.subject.type == .pull)
        #expect(pull.subject.state == .merged)
        #expect(pull.subject.number == 42)
        #expect(pull.subject.htmlURL?.absoluteString == "https://codeberg.org/forgejo/forgejo/pulls/42")
        #expect(pull.updatedAt == (try Date("2026-12-01T09:00:00Z", strategy: .iso8601)))

        // Relative avatars resolve against the instance; empty names and URLs read as missing.
        #expect(threads[1].repository.owner.avatarURL?.absoluteString == "https://codeberg.org/avatars/def")
        #expect(threads[1].repository.owner.fullName == nil)
        #expect(threads[1].subject.latestCommentURL == nil)
        #expect(threads[1].pinned)

        // Repository subjects have no state or number.
        #expect(threads[2].subject.type == .repository)
        #expect(threads[2].subject.state == nil)
        #expect(threads[2].subject.number == nil)

        let metadata = response.metadata
        #expect(metadata.nextPageURL?.absoluteString == "https://codeberg.org/api/v1/notifications?limit=50&page=2")
        #expect(metadata.totalCount == 53)
        #expect(metadata.date == (try Date("2026-12-01T10:05:00Z", strategy: .iso8601)))
        #expect(metadata.conditions.isEmpty)
    }

    @Test func sendsQueryOptions() async throws {
        let since = try Date("2026-12-01T10:00:00Z", strategy: .iso8601)
        let session = StubURLProtocol.makeSession { request in
            let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(items == [
                URLQueryItem(name: "status-types", value: "unread"),
                URLQueryItem(name: "status-types", value: "pinned"),
                URLQueryItem(name: "subject-type", value: "Pull"),
                URLQueryItem(name: "since", value: "2026-12-01T10:00:00Z"),
            ])
            return (.stub(request), Data("[]".utf8))
        }

        _ = try await GiteaClient(baseURL: baseURL, session: session).notifications(
            token: token, options: .init(statusTypes: [.unread, .pinned], subjectTypes: [.pull], since: since))
    }

    @Test func sendsValidatorsAndReportsNotModified() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.value(forHTTPHeaderField: "If-None-Match") == #""abc""#)
            return (.stub(request, status: 304), Data())
        }

        let response = try await GiteaClient(baseURL: baseURL, session: session)
            .notifications(token: token, conditions: ConditionalRequestState(etag: #""abc""#))

        guard case .notModified = response.content else {
            Issue.record("Expected notModified")
            return
        }
        #expect(response.metadata.conditions.etag == #""abc""#)
    }

    @Test func countsUnread() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.path == "/api/v1/notifications/new")
            return (.stub(request), Data(#"{"new": 7}"#.utf8))
        }

        #expect(try await GiteaClient(baseURL: baseURL, session: session).unreadCount(token: token) == 7)
    }

    @Test func fetchesCurrentUser() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.path == "/api/v1/user")
            return (.stub(request), try .fixture("user"))
        }

        let user = try await GiteaClient(baseURL: baseURL, session: session).currentUser(token: token)

        #expect(user.id == 11)
        #expect(user.login == "heaths")
        #expect(user.fullName == "Heath")
    }

    @Test func marksThreadRead() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.httpMethod == "PATCH")
            #expect(request.url?.path == "/api/v1/notifications/threads/301")
            #expect(request.url?.query == "to-status=read")
            return (.stub(request, status: 205), Data())
        }

        try await GiteaClient(baseURL: baseURL, session: session).markThreadRead(id: 301, token: token)
    }

    @Test func marksAllAndRepositoryReadBeforeACutoff() async throws {
        let cutoff = try Date("2026-12-01T10:05:00Z", strategy: .iso8601)
        let session = StubURLProtocol.makeSession { request in
            #expect(request.httpMethod == "PUT")
            #expect(request.url?.query == "last_read_at=2026-12-01T10:05:00Z&to-status=read")
            #expect(["/api/v1/notifications", "/api/v1/repos/heaths/notes/notifications"].contains(request.url?.path))
            return (.stub(request, status: 205), Data())
        }
        let client = GiteaClient(baseURL: baseURL, session: session)

        try await client.markAllRead(lastReadAt: cutoff, token: token)
        try await client.markRepositoryRead(owner: "heaths", repo: "notes", lastReadAt: cutoff, token: token)
    }

    @Test(arguments: [401, 403, 429, 500])
    func mapsErrorStatuses(status: Int) async throws {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request, status: status, headers: ["Retry-After": "30"]),
             Data(#"{"message":"token does not have at least one of required scope(s): [read:notification]","url":"https://codeberg.org/api/swagger"}"#.utf8))
        }

        do {
            _ = try await GiteaClient(baseURL: baseURL, session: session).notifications(token: token)
            Issue.record("Expected an error")
        } catch let error as GiteaError {
            switch (status, error) {
            case (401, .unauthorized), (429, .rateLimited):
                break
            case (403, .forbidden(_, let message)):
                #expect(message?.contains("read:notification") == true)
            case (500, .unexpectedStatus(let metadata, _)):
                #expect(metadata.retryAfter == .seconds(30))
            default:
                Issue.record("Unexpected \(error) for \(status)")
            }
        }
    }

    @Test(arguments: [(200, ServerFlavor.forgejo), (404, .gitea)])
    func detectsFlavor(status: Int, expected: ServerFlavor) async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.path == "/api/forgejo/v1/version")
            return (.stub(request, status: status), Data(#"{"version":"13.0.0"}"#.utf8))
        }

        #expect(try await GiteaClient(baseURL: baseURL, session: session).flavor() == expected)
    }

    @Test(arguments: [
        ("https://git.example.com/api/v1", "https://git.example.com"),
        ("https://example.com/git/api/v1/", "https://example.com/git"),
    ])
    func convertsBetweenAPIAndWebURLs(api: String, web: String) throws {
        let apiURL = try #require(URL(string: api))
        #expect(GiteaClient.webURL(forAPIBaseURL: apiURL).absoluteString == web)
        #expect(GiteaClient.apiBaseURL(forWebURL: try #require(URL(string: web))).absoluteString == api.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }

    @Test func resolvesRelativeAvatarsUnderASubPath() {
        let client = GiteaClient(baseURL: URL(string: "https://example.com/git/api/v1")!, session: .shared)
        #expect(client.resolve(URL(string: "/avatars/abc")!).absoluteString == "https://example.com/git/avatars/abc")
    }
}
