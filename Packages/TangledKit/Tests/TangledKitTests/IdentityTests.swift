import Foundation
import Testing
@testable import TangledKit

struct IdentityTests {
    @Test(arguments: [
        ("alice.tngl.sh", "alice.tngl.sh"),
        (" @Alice.Bsky.Social\n", "alice.bsky.social"),
        ("\u{202A}tangled.org\u{202C}", "tangled.org"),
    ])
    func acceptsHandles(text: String, expected: String) {
        #expect(Handle(text)?.value == expected)
    }

    @Test(arguments: ["", "alice", "abcd-efgh-ijkl-mnop", "alice@example.com", "alice example.com", "alice..com", "alice.com/x", "-a.com", "127.0.0.1", "münchen.de"])
    func rejectsOtherText(text: String) {
        #expect(Handle(text) == nil)
    }

    @Test(arguments: [
        ("did:plc:wshs7t2adsemcrrd4snkeqli", "https://plc.directory/did:plc:wshs7t2adsemcrrd4snkeqli"),
        ("did:web:example.com", "https://example.com/.well-known/did.json"),
        ("did:web:example.com:path", nil),
        ("did:web:localhost%3A3000", nil),
        ("did:plc:../../x", nil),
        ("did:key:zabc", nil),
    ] as [(String, String?)])
    func findsDocuments(did: String, expected: String?) {
        #expect(IdentityResolver.documentURL(for: did)?.absoluteString == expected)
    }

    @Test func resolvesHandleThroughItsDocument() async throws {
        let resolver = IdentityResolver(session: try Self.session())

        let identity = try await resolver.identity(for: #require(Handle("tangled.org")))

        #expect(identity == Identity(did: "did:plc:wshs7t2adsemcrrd4snkeqli", handle: Handle("tangled.org"), pdsURL: URL(string: "https://pds.example.com")!))
    }

    @Test func rejectsDocumentThatDoesNotListTheHandle() async throws {
        let resolver = IdentityResolver(session: try Self.session())

        await #expect { try await resolver.identity(for: #require(Handle("impostor.example.com"))) } throws: {
            guard case TangledError.accountNotFound = $0 else { return false }
            return true
        }
    }

    @Test func rejectsInsecurePDS() async throws {
        let insecure = String(decoding: try fixture("did-document"), as: UTF8.self).replacingOccurrences(of: "https://pds", with: "http://pds")
        let resolver = IdentityResolver(session: try Self.session(document: Data(insecure.utf8)))

        await #expect { try await resolver.identity(forDID: "did:plc:wshs7t2adsemcrrd4snkeqli") } throws: {
            guard case TangledError.accountNotFound = $0 else { return false }
            return true
        }
    }

    @Test func unknownHandleIsNotFound() async throws {
        let resolver = IdentityResolver(session: StubURLProtocol.makeSession { request in
            (.stub(request, status: 400), Data(#"{"error":"RecordNotFound","message":"record not found"}"#.utf8))
        })

        await #expect { try await resolver.identity(for: #require(Handle("nobody.tngl.sh"))) } throws: {
            guard case TangledError.accountNotFound = $0 else { return false }
            return true
        }
    }

    /// Answers every handle with tangled.org's DID, and that DID with `document`.
    static func session(document: Data? = nil) throws -> URLSession {
        let document = try document ?? fixture("did-document")
        return StubURLProtocol.makeSession { request in
            if request.url?.host() == "plc.directory" { return (.stub(request), document) }
            return (.stub(request), Data(#"{"did":"did:plc:wshs7t2adsemcrrd4snkeqli","handle":"tangled.org","pds":"https://elsewhere.example.com"}"#.utf8))
        }
    }
}
