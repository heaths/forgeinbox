import Foundation

/// Who an ATProto account is and which server hosts it.
public struct Identity: Sendable, Hashable {
    /// The account's permanent ID, such as `did:plc:…`.
    public let did: String

    /// The account's handle, if its DID document lists one.
    public let handle: Handle?

    /// The root of the account's personal data server (PDS). Always HTTPS.
    ///
    /// Users can move to another server, so look it up again rather than storing it.
    public let pdsURL: URL

    /// Creates an identity.
    public init(did: String, handle: Handle?, pdsURL: URL) {
        self.did = did
        self.handle = handle
        self.pdsURL = pdsURL
    }
}

/// The parts of a DID document this Kit reads.
struct DIDDocument: Decodable, Sendable {
    struct Service: Decodable, Sendable {
        let id: String
        let type: String
        /// A URL string for a PDS. Other services may use other shapes.
        let serviceEndpoint: String?

        private enum CodingKeys: CodingKey { case id, type, serviceEndpoint }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            type = (try? container.decode(String.self, forKey: .type)) ?? ""
            serviceEndpoint = try? container.decode(String.self, forKey: .serviceEndpoint)
        }
    }

    let id: String
    let alsoKnownAs: [String]?
    let service: [Service]?

    var handles: [Handle] {
        (alsoKnownAs ?? []).filter { $0.hasPrefix("at://") }.compactMap { Handle(String($0.dropFirst("at://".count))) }
    }

    /// The PDS root, or `nil` if there's none or it isn't HTTPS.
    var pdsURL: URL? {
        let pds = service?.first { ($0.id == "#atproto_pds" || $0.id == "\(id)#atproto_pds") && $0.type == "AtprotoPersonalDataServer" }
        guard let endpoint = pds?.serviceEndpoint, let components = URLComponents(string: endpoint),
              components.scheme == "https", let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil
        else { return nil }
        var root = URLComponents()
        root.scheme = "https"
        root.host = host
        root.port = components.port
        return root.url
    }
}
