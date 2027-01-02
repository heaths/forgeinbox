import Foundation
import GitLabKit
import os
import Testing
@testable import ForgeInbox

struct GitLabAdapterTests {
    let accountID = UUID()
    let webURL = URL(string: "https://gitlab.example.com")!

    @Test func mapsMergedMergeRequest() throws {
        let todo = try Self.todo(targetType: "MergeRequest", action: "review_requested", state: "merged",
                                 targetURL: "https://gitlab.example.com/gitlab-org/cli/-/merge_requests/7")

        let item = GitLabAdapter.makeItem(from: todo, accountID: accountID, webURL: webURL)

        #expect(item.id == "\(accountID.uuidString):102")
        #expect(item.repositoryHost == "gitlab.example.com")
        #expect(item.repositoryFullName == "gitlab-org/cli")
        #expect(item.number == 7)
        #expect(item.title == "Add a to-do command")
        #expect(item.kind == .pullRequest)
        #expect(item.state == .merged)
        #expect(item.reason == ItemReason(label: "review requested", rawValue: "review_requested"))
        #expect(item.avatarURLs.map(\.absoluteString) == ["https://secure.gravatar.com/avatar/abc?d=identicon&s=40"])
        #expect(item.webURL.absoluteString == "https://gitlab.example.com/gitlab-org/cli/-/merge_requests/7")
        #expect(item.unread)
    }

    @Test(arguments: [
        ("Issue", "opened", ItemKind.issue, ItemState.open),
        ("Issue", "closed", .issue, .closed),
        ("WorkItem", "opened", .issue, .open),
        ("MergeRequest", "locked", .pullRequest, .closed),
        ("Commit", nil, .commit, .unknown),
        ("DesignManagement::Design", nil, .other, .unknown),
    ] as [(String, String?, ItemKind, ItemState)])
    func mapsKindAndState(targetType: String, state: String?, kind: ItemKind, expected: ItemState) throws {
        let todo = try Self.todo(targetType: targetType, action: "assigned", state: state)

        let item = GitLabAdapter.makeItem(from: todo, accountID: accountID, webURL: webURL)

        #expect(item.kind == kind)
        #expect(item.state == expected)
    }

    @Test func issueClosedByMergeRequestIsCompleted() throws {
        let todo = try Self.todo(targetType: "Issue", action: "assigned", state: "closed")

        #expect(GitLabAdapter.makeItem(from: todo, details: .init(closedByMergeRequest: true), accountID: accountID, webURL: webURL).state == .completed)
        #expect(GitLabAdapter.makeItem(from: todo, details: .init(closedByMergeRequest: false), accountID: accountID, webURL: webURL).state == .closed)
        #expect(GitLabAdapter.makeItem(from: todo, accountID: accountID, webURL: webURL).state == .closed)
    }

    @Test func checksClosedIssueOnlyWhenItChanges() async throws {
        let server = ClosedIssueServer()
        let account = Account(kind: .gitlab, baseURL: URL(string: "https://gitlab.example.com/api/v4")!, login: "alice", userID: "1")
        let adapter = GitLabAdapter(account: account, session: server.session) { AccessToken("x") }

        let first = try await adapter.fetch()
        #expect(first.items.map(\.state) == [.completed])
        #expect(server.closedByRequests == 1)

        // Same issue update time: no second check.
        _ = try await adapter.fetch()
        #expect(server.closedByRequests == 1)

        // The issue changed, and its only merge request is no longer merged.
        server.update(issueUpdatedAt: "2026-12-03T10:00:00.000Z", mergeRequestState: "opened")
        let third = try await adapter.fetch()
        #expect(third.items.map(\.state) == [.closed])
        #expect(server.closedByRequests == 2)
    }

    @Test func failedCheckShowsClosed() async throws {
        let server = ClosedIssueServer(closedByStatus: 500)
        let account = Account(kind: .gitlab, baseURL: URL(string: "https://gitlab.example.com/api/v4")!, login: "alice", userID: "1")
        let adapter = GitLabAdapter(account: account, session: server.session) { AccessToken("x") }

        let result = try await adapter.fetch()

        #expect(result.items.map(\.state) == [.closed])
    }

    @Test func looksUpWhichProjectsArePublicOnceWhenNeeded() async throws {
        let server = ProjectServer()
        let account = Account(kind: .gitlab, baseURL: URL(string: "https://gitlab.com/api/v4")!, login: "alice", userID: "1")
        let adapter = GitLabAdapter(account: account, session: server.session, needsVisibility: { true }) { AccessToken("x") }

        let first = try await adapter.fetch()
        _ = try await adapter.fetch()

        // 1 is public, 2 internal, 3 can't be looked up, and 4 is a confidential issue in 1.
        #expect(first.items.filter { !$0.isPrivate }.map(\.serviceID) == ["1"])
        // The failed lookup is tried again; the others aren't.
        #expect(server.lookups == [1: 1, 2: 1, 3: 2])
    }

    @Test func skipsProjectLookupsWhenNotNeeded() async throws {
        let server = ProjectServer()
        let account = Account(kind: .gitlab, baseURL: URL(string: "https://gitlab.com/api/v4")!, login: "alice", userID: "1")
        let adapter = GitLabAdapter(account: account, session: server.session) { AccessToken("x") }

        let result = try await adapter.fetch()

        #expect(result.items.allSatisfy { $0.isPrivate })
        #expect(server.lookups.isEmpty)
    }

    @Test func mentionsShareOneLabelAndUnknownActionsKeepTheirName() throws {
        let addressed = try Self.todo(targetType: "Issue", action: "directly_addressed", state: "opened")
        let future = try Self.todo(targetType: "Issue", action: "merge_train_removed", state: "opened")

        #expect(GitLabAdapter.makeItem(from: addressed, accountID: accountID, webURL: webURL).reason?.label == "mentioned")
        #expect(GitLabAdapter.makeItem(from: future, accountID: accountID, webURL: webURL).reason?.label == "merge train removed")
    }

    @Test func groupTodoUsesPathFromURL() throws {
        let todo = try Self.todo(targetType: "Epic", action: "mentioned", state: "opened",
                                 targetURL: "https://gitlab.example.com/groups/gitlab-org/quality/-/epics/3", project: false)

        let item = GitLabAdapter.makeItem(from: todo, accountID: accountID, webURL: webURL)

        #expect(item.repositoryFullName == "gitlab-org/quality")
        #expect(item.number == 7)
        #expect(item.kind == .other)
    }

    @Test(arguments: [
        ("https://secure.gravatar.com/avatar/abc?s=80&d=identicon", "https://secure.gravatar.com/avatar/abc?d=identicon&s=40"),
        ("https://gitlab.com/uploads/-/system/user/avatar/1/avatar.png", "https://gitlab.com/uploads/-/system/user/avatar/1/avatar.png?width=40"),
        ("https://cdn.example.com/a.png", "https://cdn.example.com/a.png"),
    ])
    func sizesAvatarURL(url: String, expected: String) throws {
        #expect(GitLabAdapter.sizedAvatarURL(try #require(URL(string: url))).absoluteString == expected)
    }

    @Test func retryAfterComesFromRateLimitReset() {
        let reset = Date.now.addingTimeInterval(120)
        let response = HTTPURLResponse(url: URL(string: "https://gitlab.com/api/v4/todos")!, statusCode: 429, httpVersion: nil, headerFields: [
            "RateLimit-Limit": "2000",
            "RateLimit-Remaining": "0",
            "RateLimit-Reset": String(Int(reset.timeIntervalSince1970)),
        ])!

        let wait = GitLabError.rateLimited(ResponseMetadata(response: response)).retryAfter

        #expect(wait.map { $0 > .seconds(100) && $0 <= .seconds(120) } == true)
    }

    // MARK: - Fixtures

    static func todo(targetType: String, action: String, state: String?, targetURL: String? = nil, project: Bool = true) throws -> Todo {
        let stateJSON = state.map { #""state": "\#($0)","# } ?? ""
        let projectJSON = project ? #"{ "id": 2, "name": "cli", "path_with_namespace": "gitlab-org/cli" }"# : "null"
        let urlJSON = targetURL.map { #""\#($0)""# } ?? "null"
        let json = """
        {
          "id": 102,
          "project": \(projectJSON),
          "author": { "id": 1, "username": "root", "name": "Administrator",
                      "avatar_url": "https://secure.gravatar.com/avatar/abc?s=80&d=identicon" },
          "action_name": "\(action)",
          "target_type": "\(targetType)",
          "target": { "id": 34, "iid": 7, \(stateJSON) "title": "Add a to-do command", "created_at": "2026-11-30T09:00:00.000Z" },
          "target_url": \(urlJSON),
          "body": "Add a to-do command",
          "state": "pending",
          "created_at": "2026-12-01T10:00:00.123Z",
          "updated_at": "2026-12-01T10:00:00.123Z"
        }
        """
        return try GitLabClient.decoder.decode(Todo.self, from: Data(json.utf8))
    }
}

/// Serves one to-do for a closed issue and the merge requests that close it, counting
/// `closed_by` requests.
nonisolated struct ClosedIssueServer: Sendable {
    struct State {
        var issueUpdatedAt = "2026-12-02T10:00:00.000Z"
        var mergeRequestState = "merged"
        var closedByRequests = 0
    }

    let session: URLSession
    private let state: OSAllocatedUnfairLock<State>

    init(closedByStatus: Int = 200) {
        let state = OSAllocatedUnfairLock(initialState: State())
        self.state = state
        session = StubURLProtocol.makeSession { request in
            let path = request.url?.path ?? ""
            if path == "/api/v4/todos" {
                let updatedAt = state.withLock { $0.issueUpdatedAt }
                let json = """
                [{
                  "id": 102,
                  "project": { "id": 2, "name": "cli", "path_with_namespace": "gitlab-org/cli" },
                  "action_name": "assigned",
                  "target_type": "Issue",
                  "target": { "id": 34, "iid": 7, "state": "closed", "title": "Count to-dos",
                              "created_at": "2026-11-30T09:00:00.000Z", "updated_at": "\(updatedAt)" },
                  "target_url": "https://gitlab.example.com/gitlab-org/cli/-/issues/7",
                  "state": "pending",
                  "created_at": "2026-12-01T10:00:00.000Z",
                  "updated_at": "2026-12-01T10:00:00.000Z"
                }]
                """
                return (.stub(request), Data(json.utf8))
            }
            if path == "/api/v4/projects/2/issues/7/closed_by" {
                let mergeRequestState = state.withLock { state in
                    state.closedByRequests += 1
                    return state.mergeRequestState
                }
                let json = #"[{ "id": 50, "iid": 8, "state": "\#(mergeRequestState)" }]"#
                return (.stub(request, status: closedByStatus), Data(json.utf8))
            }
            return (.stub(request, status: 404), Data("{}".utf8))
        }
    }

    var closedByRequests: Int { state.withLock { $0.closedByRequests } }

    func update(issueUpdatedAt: String, mergeRequestState: String) {
        state.withLock {
            $0.issueUpdatedAt = issueUpdatedAt
            $0.mergeRequestState = mergeRequestState
        }
    }
}

/// Serves to-dos in a public (1), an internal (2) and a failing (3) project, plus a confidential
/// issue in the public one, counting project requests.
nonisolated struct ProjectServer: Sendable {
    let session: URLSession
    private let state: OSAllocatedUnfairLock<[Int: Int]>

    /// How often each project was requested.
    var lookups: [Int: Int] { state.withLock { $0 } }

    init() {
        let state = OSAllocatedUnfairLock(initialState: [Int: Int]())
        self.state = state
        session = StubURLProtocol.makeSession { request in
            let path = request.url?.path ?? ""
            if path == "/api/v4/todos" {
                let todos = [(1, 1, false), (2, 2, false), (3, 3, false), (4, 1, true)].map { id, project, confidential in
                    """
                    { "id": \(id), "project": { "id": \(project), "name": "p", "path_with_namespace": "g/p\(project)" },
                      "action_name": "assigned", "target_type": "Issue", "state": "pending",
                      "target": { "id": \(id), "iid": \(id), "state": "opened", "title": "Issue", "confidential": \(confidential) },
                      "target_url": "https://gitlab.com/g/p\(project)/-/issues/\(id)", "created_at": "2026-12-01T10:00:00.000Z" }
                    """
                }
                return (.stub(request), Data("[\(todos.joined(separator: ","))]".utf8))
            }
            if path.hasPrefix("/api/v4/projects/"), let id = Int(request.url?.lastPathComponent ?? "") {
                state.withLock { $0[id, default: 0] += 1 }
                if id == 3 { return (.stub(request, status: 500), Data("{}".utf8)) }
                return (.stub(request), Data(#"{ "id": \#(id), "visibility": "\#(id == 1 ? "public" : "internal")" }"#.utf8))
            }
            return (.stub(request, status: 404), Data("{}".utf8))
        }
    }
}
