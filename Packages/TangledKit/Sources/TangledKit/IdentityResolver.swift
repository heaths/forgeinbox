import Foundation

/// Looks up which account a handle belongs to and which server hosts it.
public struct IdentityResolver: Sendable {
    private let xrpc: XRPC

    /// Creates a resolver.
    public init(session: URLSession) {
        xrpc = XRPC(session: session)
    }

    /// Finds the account with this handle.
    ///
    /// Tangled's API says which DID the handle belongs to. The DID document, read from its own
    /// source, must then list the same handle, since the app password goes to the server it names.
    /// - Throws: ``TangledError/accountNotFound`` if there's no such account.
    public func identity(for handle: Handle) async throws -> Identity {
        let document = try await document(for: did(for: handle))
        guard document.handles.contains(handle), let pdsURL = document.pdsURL else { throw TangledError.accountNotFound }
        return Identity(did: document.id, handle: handle, pdsURL: pdsURL)
    }

    /// Finds an account by its DID, for example to see whether it moved to another server.
    public func identity(forDID did: String) async throws -> Identity {
        let document = try await document(for: did)
        guard let pdsURL = document.pdsURL else { throw TangledError.accountNotFound }
        return Identity(did: did, handle: document.handles.first, pdsURL: pdsURL)
    }

    private func did(for handle: Handle) async throws -> String {
        do {
            let request = XRPC.request("blue.microcosm.identity.resolveMiniDoc", at: TangledClient.apiURL,
                                       query: [URLQueryItem(name: "identifier", value: handle.value)])
            return try await xrpc.send(request, as: MiniDoc.self).value.did
        } catch TangledError.unexpectedStatus(let metadata, _) where [400, 404].contains(metadata.statusCode) {
            throw TangledError.accountNotFound
        }
    }

    private func document(for did: String) async throws -> DIDDocument {
        guard let url = Self.documentURL(for: did) else { throw TangledError.accountNotFound }
        let document: DIDDocument
        do {
            document = try await xrpc.send(XRPC.request(url)).value
        } catch TangledError.unexpectedStatus(let metadata, _) where [404, 410].contains(metadata.statusCode) {
            throw TangledError.accountNotFound
        }
        guard document.id == did else { throw TangledError.invalidResponse }
        return document
    }

    /// Where a DID's document lives, or `nil` for DIDs that ATProto doesn't support.
    static func documentURL(for did: String) -> URL? {
        if did.wholeMatch(of: /did:plc:[a-z2-7]{24}/) != nil {
            return URL(string: "https://plc.directory/\(did)")
        }
        // ATProto only allows a bare host name here: no port and no path.
        if did.hasPrefix("did:web:"), let host = Handle(String(did.dropFirst("did:web:".count))), did == "did:web:\(host)" {
            return URL(string: "https://\(host)/.well-known/did.json")
        }
        return nil
    }
}

/// Bobbin's short form of a DID document.
struct MiniDoc: Decodable, Sendable {
    let did: String
    let handle: String
}
