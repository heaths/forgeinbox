import Foundation
import GitLabKit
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
