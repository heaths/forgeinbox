import Foundation
import GitHubKit
import Testing
@testable import ForgeInbox

struct GitHubAdapterTests {
    let accountID = UUID()

    @Test func mapsClosedIssueWithDetails() throws {
        let thread = try Self.thread(type: "Issue", path: "issues/123", reason: "comment")
        let details = try Self.details(state: "closed", stateReason: "completed")

        let item = GitHubAdapter.makeItem(from: thread, details: details, accountID: accountID)

        #expect(item.id == "\(accountID.uuidString):1")
        #expect(item.repositoryHost == "github.com")
        #expect(item.repositoryFullName == "octocat/Hello-World")
        #expect(item.number == 123)
        #expect(item.kind == .issue)
        #expect(item.state == .completed)
        #expect(item.reason == ItemReason(label: "commented", rawValue: "comment"))
        #expect(item.avatarURLs.map(\.lastPathComponent) == ["2", "1"])
        #expect(item.webURL.absoluteString == "https://github.com/octocat/Hello-World/issues/123")
    }

    @Test func mapsPullRequestWithoutDetails() throws {
        let thread = try Self.thread(type: "PullRequest", path: "pulls/42", reason: "some_new_reason")

        let item = GitHubAdapter.makeItem(from: thread, details: nil, accountID: accountID)

        #expect(item.number == 42)
        #expect(item.kind == .pullRequest)
        #expect(item.state == .unknown)
        #expect(item.reason?.label == "some new reason")
        #expect(item.webURL.absoluteString == "https://github.com/octocat/Hello-World/pull/42")
    }

    @Test(arguments: [
        ("PullRequest", "closed", nil as String?, true as Bool?, ItemState.merged),
        ("PullRequest", "closed", nil, false, .closed),
        ("Issue", "closed", "not_planned", nil, .closed),
        ("Issue", "open", nil, nil, .open),
    ])
    func mapsState(type: String, state: String, stateReason: String?, merged: Bool?, expected: ItemState) throws {
        let details = try Self.details(state: state, stateReason: stateReason, merged: merged)
        #expect(GitHubAdapter.state(for: SubjectType(rawValue: type), details: details) == expected)
    }

    // MARK: - Fixtures

    static func thread(type: String, path: String, reason: String) throws -> NotificationThread {
        let json = """
        {
          "id": "1",
          "repository": {
            "id": 1, "name": "Hello-World", "full_name": "octocat/Hello-World", "private": false,
            "html_url": "https://github.com/octocat/Hello-World",
            "owner": { "id": 1, "login": "octocat", "avatar_url": "https://avatars.githubusercontent.com/u/1" }
          },
          "subject": {
            "title": "Greetings", "type": "\(type)",
            "url": "https://api.github.com/repos/octocat/Hello-World/\(path)"
          },
          "reason": "\(reason)", "unread": true, "updated_at": "2026-11-27T12:00:00Z",
          "url": "https://api.github.com/notifications/threads/1"
        }
        """
        return try decoder.decode(NotificationThread.self, from: Data(json.utf8))
    }

    static func details(state: String, stateReason: String? = nil, merged: Bool? = nil) throws -> SubjectDetails {
        // JSONSerialization writes null for missing optionals the way the API does.
        let object: [String: Any] = [
            "number": 123,
            "state": state,
            "state_reason": stateReason as Any? ?? NSNull(),
            "merged": merged as Any? ?? NSNull(),
            "html_url": "https://github.com/octocat/Hello-World/issues/123",
            "user": ["id": 2, "login": "monalisa", "avatar_url": "https://avatars.githubusercontent.com/u/2"],
        ]
        let data = try JSONSerialization.data(withJSONObject: object)
        return try decoder.decode(SubjectDetails.self, from: data)
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
