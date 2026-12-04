import Foundation
import Testing
@testable import GitHubKit

struct GitHubClientTests {
    let token = AccessToken("test-token")

    @Test func listsNotificationsAndReadsMetadata() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.path == "/notifications")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
            #expect(request.value(forHTTPHeaderField: "X-GitHub-Api-Version") == GitHubClient.apiVersion)
            #expect(request.value(forHTTPHeaderField: "If-Modified-Since") == nil)

            return (.stub(request, headers: [
                "Date": "Thu, 27 Nov 2026 12:05:00 GMT",
                "Last-Modified": "Thu, 27 Nov 2026 12:00:00 GMT",
                "X-Poll-Interval": "60",
                "x-ratelimit-limit": "5000",
                "x-ratelimit-remaining": "4999",
                "x-ratelimit-reset": "1796112000",
                "Link": #"<https://api.github.com/notifications?page=2>; rel="next", <https://api.github.com/notifications?page=3>; rel="last""#,
            ]), try .fixture("notifications"))
        }

        let response = try await GitHubClient(session: session).notifications(token: token)

        guard case .modified(let threads) = response.content else {
            Issue.record("Expected content")
            return
        }
        #expect(threads.map(\.id) == ["1", "2"])
        #expect(threads[0].subject.type == .issue)
        #expect(threads[1].reason == .reviewRequested)
        #expect(threads[1].webURL.absoluteString == "https://github.com/octocat/Hello-World/pull/42")

        let metadata = response.metadata
        #expect(metadata.conditions.lastModified == "Thu, 27 Nov 2026 12:00:00 GMT")
        #expect(metadata.pollInterval == .seconds(60))
        #expect(metadata.rateLimit?.remaining == 4999)
        #expect(metadata.nextPageURL?.query == "page=2")
        #expect(metadata.date == (try Date("2026-11-27T12:05:00Z", strategy: .iso8601)))
    }

    @Test func returnsNotModifiedAndKeepsValidators() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.value(forHTTPHeaderField: "If-Modified-Since") == "Thu, 27 Nov 2026 12:00:00 GMT")
            return (.stub(request, status: 304, headers: ["X-Poll-Interval": "120"]), Data())
        }
        let conditions = ConditionalRequestState(lastModified: "Thu, 27 Nov 2026 12:00:00 GMT")

        let response = try await GitHubClient(session: session).notifications(token: token, conditions: conditions)

        guard case .notModified = response.content else {
            Issue.record("Expected notModified")
            return
        }
        #expect(response.metadata.conditions == conditions)
        #expect(response.metadata.pollInterval == .seconds(120))
    }

    @Test func throwsRateLimitedOnForbiddenWithNoneRemaining() async throws {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request, status: 403, headers: [
                "x-ratelimit-limit": "5000",
                "x-ratelimit-remaining": "0",
                "x-ratelimit-reset": "1796112000",
            ]), Data(#"{"message":"API rate limit exceeded"}"#.utf8))
        }

        await #expect {
            try await GitHubClient(session: session).notifications(token: token)
        } throws: { error in
            guard case GitHubError.rateLimited(let metadata) = error else { return false }
            return metadata.rateLimit?.remaining == 0
        }
    }

    @Test func markAllReadSendsLastReadAt() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.httpMethod == "PUT")
            let body = try #require(request.httpBody)
            #expect(String(decoding: body, as: UTF8.self) == #"{"last_read_at":"2026-11-28T08:30:00Z"}"#)
            return (.stub(request, status: 205), Data())
        }
        let date = try Date("2026-11-28T08:30:00Z", strategy: .iso8601)

        try await GitHubClient(session: session).markAllRead(lastReadAt: date, token: token)
    }

    @Test func fetchesSubjectDetails() async throws {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request), try .fixture("issue"))
        }
        let url = try #require(URL(string: "https://api.github.com/repos/octocat/Hello-World/issues/123"))

        let details = try await GitHubClient(session: session).subjectDetails(at: url, token: token)

        #expect(details.number == 123)
        #expect(!details.isOpen)
        #expect(details.stateReason == .completed)
        #expect(details.user?.login == "monalisa")
    }

    @Test func fetchesRelease() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.path == "/repos/octocat/Hello-World/releases/123456")
            return (.stub(request), try .fixture("release"))
        }
        let url = try #require(URL(string: "https://api.github.com/repos/octocat/Hello-World/releases/123456"))

        let release = try await GitHubClient(session: session).release(at: url, token: token)

        #expect(release.tagName == "v1.0.0")
        #expect(release.htmlURL.absoluteString == "https://github.com/octocat/Hello-World/releases/tag/v1.0.0")
        #expect(release.author?.login == "monalisa")
    }

    @Test func fetchesAuthenticatedUser() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.path == "/user")
            return (.stub(request), Data(#"{"id":2,"login":"monalisa","avatar_url":"https://avatars.githubusercontent.com/u/2"}"#.utf8))
        }

        let user = try await GitHubClient(session: session).authenticatedUser(token: token)

        #expect(user.id == 2)
        #expect(user.login == "monalisa")
    }

    @Test(arguments: [
        ("https://api.github.com", "https://github.com"),
        ("https://ghe.example.com/api/v3", "https://ghe.example.com"),
    ])
    func derivesWebURLFromAPIBaseURL(api: String, web: String) throws {
        let url = try #require(URL(string: api))
        #expect(GitHubClient.webURL(forAPIBaseURL: url).absoluteString == web)
    }

    @Test(arguments: [
        ("https://api.github.com/repos/o/r/issues/1", "https://github.com/o/r/issues/1"),
        ("https://api.github.com/repos/o/r/pulls/2", "https://github.com/o/r/pull/2"),
        ("https://api.github.com/repos/o/r/commits/abc", "https://github.com/o/r/commit/abc"),
        ("https://ghe.example.com/api/v3/repos/o/r/pulls/3", "https://ghe.example.com/o/r/pull/3"),
    ])
    func convertsAPIURLsToWebURLs(api: String, web: String) throws {
        let url = try #require(URL(string: api))
        #expect(NotificationThread.webURL(forAPIURL: url)?.absoluteString == web)
    }
}
