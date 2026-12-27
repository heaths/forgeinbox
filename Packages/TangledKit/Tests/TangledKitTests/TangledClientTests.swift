import Foundation
import Testing
@testable import TangledKit

struct TangledClientTests {
    let token = ServiceToken("service", expiresAt: .distantFuture)
    static let repo = "did:plc:j5hmlfdrwkvtxm7cjmu7j2is"

    @Test func listsNotifications() async throws {
        let data = try fixture("notifications")
        let client = TangledClient(session: StubURLProtocol.makeSession { request in
            #expect(request.url?.host() == "notifs.tangled.network")
            #expect(request.url?.path() == "/xrpc/org.tangled.temp.notification.listNotifications")
            #expect(request.query("read") == ["unread"])
            #expect(request.query("category") == ["work"])
            #expect(request.query("limit") == ["100"])
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer service")
            return (.stub(request), data)
        })

        let entries = try await client.notifications(token: token, options: .init(unreadOnly: true, category: .work)).value

        #expect(entries.map(\.type) == [.pullCommented, NotificationType(rawValue: "something_new")])
        #expect(entries.map(\.read) == [false, true])
        #expect(entries[0].issueAt == nil)
        #expect(entries[0].pullAt == "at://\(Self.repo)/org.tangled.track.ticket/5082")
        #expect(entries[0].createdAt > entries[1].createdAt)
    }

    @Test func marksRead() async throws {
        let client = TangledClient(session: StubURLProtocol.makeSession { request in
            #expect(request.httpMethod == "POST")
            #expect(request.jsonBody["uri"] as? String == "at://x/y/z")
            #expect(request.jsonBody["read"] as? Bool == true)
            return (.stub(request), Data())
        })

        try await client.updateSeen(uri: "at://x/y/z", token: token)
    }

    @Test func fetchesTicketsWithoutOldFormatOnes() async throws {
        let data = try fixture("tickets")
        let client = TangledClient(session: StubURLProtocol.makeSession { request in
            #expect(request.query("uris") == ["at://\(Self.repo)/org.tangled.track.ticket/5080"])
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            return (.stub(request), data)
        })

        let tickets = try await client.tickets(at: ["at://\(Self.repo)/org.tangled.track.ticket/5080", "at://\(Self.repo)/sh.tangled.repo.issue/3abc"])

        #expect(tickets.count == 2)
        let issue = try #require(tickets["at://\(Self.repo)/org.tangled.track.ticket/5080"])
        #expect(issue.title.text == "permalink does not use did")
        #expect(issue.state == .open)
        #expect(!issue.isPull)
        let pull = try #require(tickets["at://\(Self.repo)/org.tangled.track.ticket/5082"])
        #expect(pull.state == .completed)
        #expect(pull.isPull)
    }

    @Test func batchesRequests() async throws {
        let sizes = Recorder<Int>()
        let client = TangledClient(session: StubURLProtocol.makeSession { request in
            sizes.record(request.query("uris").count)
            return (.stub(request), Data(#"{"items":[]}"#.utf8))
        })

        _ = try await client.tickets(at: (1...120).map { "at://\(Self.repo)/org.tangled.track.ticket/\($0)" })
        #expect(sizes.values == [50, 50, 20])

        _ = try await client.tickets(at: [])
        #expect(sizes.values.count == 3)
    }

    @Test func fetchesRepositoriesByDID() async throws {
        let data = try fixture("repositories")
        let client = TangledClient(session: StubURLProtocol.makeSession { request in (.stub(request), data) })

        let repositories = try await client.repositories(dids: [Self.repo])

        #expect(repositories[Self.repo]?.declaration.name == "core")
        #expect(repositories[Self.repo]?.declaration.owner == "did:plc:wshs7t2adsemcrrd4snkeqli")
    }

    @Test(arguments: [401, 403])
    func rejectedTokenIsForbidden(status: Int) async throws {
        let client = TangledClient(session: StubURLProtocol.makeSession { request in
            (.stub(request, status: status), Data(#"{"error":"Auth","message":"token expired"}"#.utf8))
        })

        await #expect { try await client.notifications(token: token) } throws: {
            guard case TangledError.forbidden(_, message: "token expired") = $0 else { return false }
            return true
        }
    }

    @Test func readsRetryWaits() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func wait(_ headers: [String: String], status: Int = 429) -> Duration? {
            let response = HTTPURLResponse(url: URL(string: "https://x.example")!, statusCode: status, httpVersion: nil, headerFields: headers)!
            return ResponseMetadata(response: response, now: now).retryAfter
        }
        #expect(wait(["Retry-After": "90"]) == .seconds(90))
        #expect(wait(["RateLimit-Reset": "1800000120"]) == .seconds(120))
        #expect(wait(["RateLimit-Reset": "30"]) == .seconds(30))
        #expect(wait(["RateLimit-Reset": "1800000120"], status: 200) == nil)
    }

    @Test func buildsAvatarURL() {
        #expect(TangledClient.avatarURL(did: "did:plc:abc", size: 40).absoluteString == "https://tangled.org/avatar/did:plc:abc?size=40")
    }
}
