import Foundation
import os
import TangledKit
@testable import ForgeInbox

/// Stands in for a user's PDS and Tangled's services, and records what was asked of them.
nonisolated struct FakeTangled: Sendable {
    static let did = "did:plc:aaaaaaaaaaaaaaaaaaaaaaaa"
    static let repo = "did:plc:j5hmlfdrwkvtxm7cjmu7j2is"
    static let owner = "did:plc:wshs7t2adsemcrrd4snkeqli"

    /// The address of ticket `key` in ``repo``.
    static func ticket(_ key: Int) -> String { "at://\(repo)/org.tangled.track.ticket/\(key)" }

    struct Entry: Sendable {
        var uri: String
        var type = "issue_commented"
        var category = "work"
        var createdAt = "2026-12-26T10:00:00Z"
        var issue: String?
        var pull: String?
        var repo: String? = FakeTangled.repo
        var actor = "did:plc:bbbbbbbbbbbbbbbbbbbbbbbb"
    }

    struct State {
        var entries: [Entry] = []
        /// Ticket JSON by address.
        var tickets: [String: String] = [:]
        var detailsStatus = 200
        /// The scope of new sessions' access tokens.
        var scope = "com.atproto.appPass"
        var appPassword = "app-pass"
        /// Whether sessions still work; false makes the server reject access and refresh tokens.
        var sessionsValid = true
        /// Access tokens the server says are expired.
        var expiredAccess: Set<String> = []
        /// Service tokens the notification service rejects.
        var rejectedServiceTokens: Set<String> = []
        /// Notifications that can't be marked read.
        var stuck: Set<String> = []

        /// The browser session's current tokens; using any other ends it, as real servers do.
        var oauthAccess: String?
        var oauthRefresh: String?
        /// Access tokens of other sessions that also work.
        var otherAccess: Set<String> = []
        /// Runs while the server handles a refresh.
        var onRefresh: (@Sendable () -> Void)?
        /// The DID the authorization server says signed in.
        var oauthSubject = FakeTangled.did
        var supportsOAuth = true
        /// The `state` of the latest pushed authorization request.
        var oauthState = ""

        var issued = 0
        var seen: [String] = []
        /// The methods requested, without their namespaces, and the hosts they went to.
        var requests: [String] = []
        var hosts: Set<String> = []
        var passwordHosts: Set<String> = []
    }

    let session: URLSession
    private let state: OSAllocatedUnfairLock<State>

    init() {
        let state = OSAllocatedUnfairLock(initialState: State())
        self.state = state
        session = StubURLProtocol.makeSession { request in
            state.withLock { state in
                let (status, body) = Self.respond(to: request, &state)
                return (.stub(request, status: status), Data(body.utf8))
            }
        }
    }

    func update(_ change: @Sendable (inout State) -> Void) { state.withLock { change(&$0) } }
    var current: State { state.withLock { $0 } }

    /// How many times `method` was requested.
    func count(_ method: String) -> Int { current.requests.count { $0 == method } }

    private static func respond(to request: URLRequest, _ state: inout State) -> (Int, String) {
        let url = request.url!
        let method = String(url.lastPathComponent.split(separator: ".").last ?? "")
        let bearer = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "") ?? ""
        let form = URLComponents(string: "?" + String(decoding: request.httpBody ?? Data(), as: UTF8.self))?.queryItems ?? []
        let field = { (name: String) in form.first { $0.name == name }?.value }
        let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:]
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        state.hosts.insert(url.host() ?? "")

        if url.host() == "plc.directory" {
            return (200, """
            {"id":"\(did)","alsoKnownAs":["at://alice.tngl.sh"],
             "service":[{"id":"#atproto_pds","type":"AtprotoPersonalDataServer","serviceEndpoint":"https://pds.example.com"}]}
            """)
        }
        state.requests.append(method)
        switch method {
        case "oauth-protected-resource":
            return state.supportsOAuth ? (200, #"{"authorization_servers":["https://auth.example.com"]}"#) : (404, "{}")
        case "oauth-authorization-server":
            return (200, """
            {"issuer":"https://auth.example.com","authorization_endpoint":"https://auth.example.com/oauth/authorize",
             "token_endpoint":"https://auth.example.com/oauth/token","revocation_endpoint":"https://auth.example.com/oauth/revoke",
             "pushed_authorization_request_endpoint":"https://auth.example.com/oauth/par"}
            """)
        case "par":
            state.oauthState = field("state") ?? ""
            return (201, #"{"request_uri":"urn:request:1","expires_in":299}"#)
        case "token":
            if field("grant_type") == "refresh_token", field("refresh_token") != state.oauthRefresh {
                state.oauthAccess = nil
                state.oauthRefresh = nil
                return (400, #"{"error":"invalid_grant"}"#)
            }
            if field("grant_type") == "refresh_token" { state.onRefresh?() }
            state.issued += 1
            state.oauthAccess = "access-\(state.issued)"
            state.oauthRefresh = "refresh-\(state.issued)"
            return (200, """
            {"access_token":"access-\(state.issued)","refresh_token":"refresh-\(state.issued)","token_type":"DPoP","expires_in":3600,
             "sub":"\(state.oauthSubject)","scope":"\(AuthorizationCodeFlow.notificationScopes.joined(separator: " "))"}
            """)
        case "revoke":
            if field("token") == state.oauthRefresh {
                state.oauthAccess = nil
                state.oauthRefresh = nil
            }
            return (200, "")
        case "getServiceAuth" where bearer.hasPrefix("DPoP "):
            let access = String(bearer.dropFirst("DPoP ".count))
            guard access == state.oauthAccess || state.otherAccess.contains(access) else { return (401, #"{"error":"invalid_token"}"#) }
            state.issued += 1
            return (200, #"{"token":"service-\#(state.issued)"}"#)
        case "createSession":
            state.passwordHosts.insert(url.host() ?? "")
            guard body["password"] as? String == state.appPassword else {
                return (401, #"{"error":"AuthenticationRequired","message":"Invalid identifier or password"}"#)
            }
            state.sessionsValid = true
            return (200, sessionBody(&state))
        case "refreshSession":
            guard state.sessionsValid else { return (400, #"{"error":"ExpiredToken","message":"Token has been revoked"}"#) }
            return (200, sessionBody(&state))
        case "deleteSession":
            return (200, "")
        case "getServiceAuth":
            guard state.sessionsValid, !state.expiredAccess.contains(bearer) else { return (400, #"{"error":"ExpiredToken","message":"Token has expired"}"#) }
            state.issued += 1
            return (200, #"{"token":"service-\#(state.issued)"}"#)
        case "listNotifications":
            guard !state.rejectedServiceTokens.contains(bearer) else { return (403, #"{"error":"Auth","message":"token expired"}"#) }
            return (200, #"{"notifications":[\#(state.entries.filter { !state.seen.contains($0.uri) }.map(json).joined(separator: ","))],"workUnreadCount":0,"socialUnreadCount":0}"#)
        case "updateSeen":
            let uri = body["uri"] as? String ?? ""
            guard !state.stuck.contains(uri) else { return (500, #"{"error":"Internal","message":"internal error"}"#) }
            state.seen.append(uri)
            return (200, "")
        case "getTickets":
            let items = query.compactMap(\.value).compactMap { uri in state.tickets[uri].map { #"{"uri":"\#(uri)","value":\#($0)}"# } }
            return (state.detailsStatus, #"{"items":[\#(items.joined(separator: ","))]}"#)
        case "getReposByRepoDids":
            return (state.detailsStatus, #"{"items":[{"uri":"at://\#(repo)/org.tangled.repo.manifest/self","value":{"declaration":{"name":"core","owner":"\#(owner)"}}}]}"#)
        case "resolveMiniDoc":
            let identifier = query.first?.value ?? ""
            let person = identifier == owner ? (owner, "tangled.org") : (did, "alice.tngl.sh")
            guard [owner, did, "alice.tngl.sh"].contains(identifier) else { return (400, #"{"error":"RecordNotFound"}"#) }
            return (200, #"{"did":"\#(person.0)","handle":"\#(person.1)","pds":"https://pds.example.com"}"#)
        default:
            return (404, "{}")
        }
    }

    private static func sessionBody(_ state: inout State) -> String {
        state.issued += 1
        let claims = Data(#"{"scope":"\#(state.scope)","n":\#(state.issued)}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        return #"{"did":"\#(did)","handle":"alice.tngl.sh","accessJwt":"e30.\#(claims).sig","refreshJwt":"refresh-\#(state.issued)"}"#
    }

    private static func json(_ entry: Entry) -> String {
        let optional = [("repoDid", entry.repo), ("issueAt", entry.issue), ("pullAt", entry.pull)]
            .compactMap { name, value in value.map { #","\#(name)":"\#($0)""# } }.joined()
        return #"{"uri":"\#(entry.uri)","type":"\#(entry.type)","category":"\#(entry.category)","actorDid":"\#(entry.actor)","read":false,"createdAt":"\#(entry.createdAt)"\#(optional)}"#
    }
}
