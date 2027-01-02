import Foundation
import Testing
@testable import GitLabKit

struct GitLabClientTests {
    let token = AccessToken("test-token")
    let baseURL = URL(string: "https://gitlab.example.com/api/v4")!

    @Test func listsTodosAndReadsMetadata() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.path == "/api/v4/todos")
            #expect(request.url?.query == "per_page=100")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
            #expect(request.value(forHTTPHeaderField: "If-None-Match") == nil)

            return (.stub(request, headers: [
                "Date": "Tue, 01 Dec 2026 10:05:00 GMT",
                "ETag": #"W/"abc""#,
                "RateLimit-Limit": "2000",
                "RateLimit-Observed": "3",
                "RateLimit-Remaining": "1997",
                "RateLimit-Reset": "1796112000",
                "Link": #"<https://gitlab.example.com/api/v4/todos?page=2&per_page=100>; rel="next", <https://gitlab.example.com/api/v4/todos?page=1&per_page=100>; rel="first""#,
                "x-next-page": "2",
            ]), try .fixture("todos"))
        }

        let response = try await GitLabClient(baseURL: baseURL, session: session).todos(token: token, options: .init(perPage: 100))

        guard case .modified(let todos) = response.content else {
            Issue.record("Expected content")
            return
        }
        #expect(todos.map(\.id) == [102, 98, 97, 96])

        let mergeRequest = todos[0]
        #expect(mergeRequest.project?.pathWithNamespace == "gitlab-org/cli")
        #expect(mergeRequest.actionName == .reviewRequested)
        #expect(mergeRequest.targetType == .mergeRequest)
        #expect(mergeRequest.target?.iid == 7)
        #expect(mergeRequest.target?.state == .merged)
        #expect(mergeRequest.state == .pending)
        #expect(mergeRequest.createdAt == (try Date("2026-12-01T10:00:00.123Z", strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))))

        // Relative avatars resolve against the instance.
        #expect(todos[1].author?.avatarURL?.absoluteString == "https://gitlab.example.com/uploads/-/system/user/avatar/2/avatar.png")

        // A commit's string ID doesn't stop the rest of the target decoding.
        #expect(todos[2].target?.title == "Fix the build")
        #expect(todos[2].target?.iid == nil)

        // Group-level to-dos have no project, and unknown actions decode as-is.
        #expect(todos[3].project == nil)
        #expect(todos[3].group?.fullPath == "gitlab-org/quality")
        #expect(todos[3].actionName.rawValue == "some_future_action")

        let metadata = response.metadata
        #expect(metadata.conditions.etag == #"W/"abc""#)
        #expect(metadata.rateLimit?.remaining == 1997)
        #expect(metadata.rateLimit?.observed == 3)
        #expect(metadata.nextPageURL?.query == "page=2&per_page=100")
        #expect(metadata.date == (try Date("2026-12-01T10:05:00Z", strategy: .iso8601)))
    }

    @Test func followsNextPageHeaderWithoutLink() async throws {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request, headers: ["x-next-page": "3"]), Data("[]".utf8))
        }

        let response = try await GitLabClient(baseURL: baseURL, session: session)
            .todos(at: try #require(URL(string: "https://gitlab.example.com/api/v4/todos?page=2&per_page=20")), token: token)

        let next = try #require(response.metadata.nextPageURL)
        let query = URLComponents(url: next, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(Set(query) == [URLQueryItem(name: "page", value: "3"), URLQueryItem(name: "per_page", value: "20")])
    }

    @Test func emptyNextPageMeansLastPage() async throws {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request, headers: ["x-next-page": ""]), Data("[]".utf8))
        }

        let response = try await GitLabClient(baseURL: baseURL, session: session).todos(token: token)

        #expect(response.metadata.nextPageURL == nil)
    }

    @Test func returnsNotModifiedAndKeepsValidator() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.value(forHTTPHeaderField: "If-None-Match") == #"W/"abc""#)
            return (.stub(request, status: 304), Data())
        }
        let conditions = ConditionalRequestState(etag: #"W/"abc""#)

        let response = try await GitLabClient(baseURL: baseURL, session: session).todos(token: token, conditions: conditions)

        guard case .notModified = response.content else {
            Issue.record("Expected notModified")
            return
        }
        #expect(response.metadata.conditions == conditions)
    }

    @Test func throwsRateLimitedWithRetryAfter() async throws {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request, status: 429, headers: ["Retry-After": "30", "RateLimit-ResetTime": "Tue, 01 Dec 2026 10:06:00 GMT"]),
             Data("Retry later".utf8))
        }

        await #expect {
            try await GitLabClient(baseURL: baseURL, session: session).todos(token: token)
        } throws: { error in
            guard case GitLabError.rateLimited(let metadata) = error else { return false }
            return metadata.retryAfter == .seconds(30)
        }
    }

    @Test func throwsInsufficientScope() async throws {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request, status: 403), Data(#"""
            {"error":"insufficient_scope","error_description":"The request requires higher privileges than provided by the access token.","scope":"api"}
            """#.utf8))
        }

        await #expect {
            try await GitLabClient(baseURL: baseURL, session: session).markTodoDone(id: 102, token: token)
        } throws: { error in
            guard case GitLabError.insufficientScope(_, let scope) = error else { return false }
            return scope == "api"
        }
    }

    @Test func throwsUnauthorized() async throws {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request, status: 401), Data(#"{"message":"401 Unauthorized"}"#.utf8))
        }

        await #expect {
            try await GitLabClient(baseURL: baseURL, session: session).currentUser(token: token)
        } throws: { error in
            guard case GitLabError.unauthorized = error else { return false }
            return true
        }
    }

    @Test func reportsMessageFromOtherErrors() async throws {
        let session = StubURLProtocol.makeSession { request in
            (.stub(request, status: 404), Data(#"{"message":"404 Not found"}"#.utf8))
        }

        await #expect {
            try await GitLabClient(baseURL: baseURL, session: session).markTodoDone(id: 1, token: token)
        } throws: { error in
            guard case GitLabError.unexpectedStatus(let metadata, let message) = error else { return false }
            return metadata.statusCode == 404 && message == "404 Not found"
        }
    }

    @Test func marksTodoDone() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.path == "/api/v4/todos/102/mark_as_done")
            return (.stub(request, status: 201), Data("{}".utf8))
        }

        try await GitLabClient(baseURL: baseURL, session: session).markTodoDone(id: 102, token: token)
    }

    @Test func marksAllTodosDone() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.path == "/api/v4/todos/mark_as_done")
            return (.stub(request, status: 204), Data())
        }

        try await GitLabClient(baseURL: baseURL, session: session).markAllTodosDone(token: token)
    }

    @Test func listsMergeRequestsClosingIssue() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.path == "/api/v4/projects/2/issues/7/closed_by")
            #expect(request.url?.query == "per_page=100")
            return (.stub(request), try .fixture("closed_by"))
        }

        let mergeRequests = try await GitLabClient(baseURL: baseURL, session: session)
            .mergeRequestsClosingIssue(projectID: 2, issueIID: 7, token: token)

        #expect(mergeRequests.map(\.iid) == [9, 8])
        #expect(mergeRequests.map(\.state) == [.opened, .merged])
        #expect(mergeRequests[0].mergedAt == nil)
        #expect(mergeRequests[1].mergedAt == (try Date("2026-12-01T12:00:00Z", strategy: .iso8601)))
    }

    @Test func fetchesProjectVisibility() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.path == "/api/v4/projects/2")
            return (.stub(request), try .fixture("project"))
        }

        let visibility = try await GitLabClient(baseURL: baseURL, session: session).projectVisibility(projectID: 2, token: token)

        #expect(visibility == .internal)
    }

    @Test func fetchesCurrentUserWithAbsoluteAvatar() async throws {
        let session = StubURLProtocol.makeSession { request in
            #expect(request.url?.absoluteString == "https://gitlab.example.com/gitlab/api/v4/user")
            return (.stub(request), try .fixture("user"))
        }
        // An instance served under a relative URL root.
        let client = GitLabClient(baseURL: try #require(URL(string: "https://gitlab.example.com/gitlab/api/v4")), session: session)

        let user = try await client.currentUser(token: token)

        #expect(user.id == 42)
        #expect(user.username == "heaths")
        #expect(user.avatarURL?.absoluteString == "https://gitlab.example.com/gitlab/uploads/-/system/user/avatar/42/avatar.png")
    }

    @Test(arguments: [
        ("https://gitlab.com/api/v4", "https://gitlab.com"),
        ("https://gitlab.example.com/gitlab/api/v4/", "https://gitlab.example.com/gitlab"),
    ])
    func webURLStripsAPIPath(api: String, web: String) throws {
        #expect(GitLabClient.webURL(forAPIBaseURL: try #require(URL(string: api))).absoluteString == web)
    }

    @Test func tokenDescriptionIsRedacted() {
        #expect(!String(describing: token).contains("test-token"))
    }
}
