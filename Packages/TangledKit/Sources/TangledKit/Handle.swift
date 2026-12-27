import Foundation

/// An ATProto handle: a domain name such as `alice.tngl.sh` or `alice.bsky.social`.
public struct Handle: Sendable, Hashable, CustomStringConvertible {
    /// The handle in lowercase, without a leading `@`.
    public let value: String

    /// Reads a handle the user typed, or returns `nil` if it isn't a full domain name.
    ///
    /// Checks the text without any request, so an app password pasted into the wrong field,
    /// which has no dot, never leaves the device.
    public init?(_ text: String) {
        // Handles copied from a web page can carry invisible direction marks.
        let visible = String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .format }))
        var trimmed = visible.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.hasPrefix("@") { trimmed.removeFirst() }

        let labels = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard trimmed.utf8.count <= 253, labels.count >= 2, labels.allSatisfy(Self.isValidLabel),
              let first = labels.last?.first, first.isLetter
        else { return nil }
        value = trimmed
    }

    public var description: String { value }

    private static func isValidLabel(_ label: Substring) -> Bool {
        (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
            && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
}
