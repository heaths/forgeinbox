import Foundation

/// The fields this Kit reads from a merge request.
public struct MergeRequest: Decodable, Sendable, Hashable, Identifiable {
    /// The merge request's ID across the instance.
    public let id: Int

    /// The merge request's number within its project.
    public let iid: Int?

    /// The merge request's state, such as `opened` or `merged`.
    public let state: TargetState?

    /// When it was merged, if it was.
    public let mergedAt: Date?

    /// The merge request's web URL.
    public let webURL: URL?

    enum CodingKeys: String, CodingKey {
        case id, iid, state
        case mergedAt = "merged_at"
        case webURL = "web_url"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        iid = try? container.decodeIfPresent(Int.self, forKey: .iid)
        state = try? container.decodeIfPresent(TargetState.self, forKey: .state)
        mergedAt = try? container.decodeIfPresent(Date.self, forKey: .mergedAt)
        webURL = try? container.decodeIfPresent(URL.self, forKey: .webURL)
    }
}
