import Foundation

/// Reads a file from `Fixtures`.
func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")!)
}

/// Collects values from a stub's handler, which runs on URLSession's threads.
final class Recorder<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Value] = []

    var values: [Value] { lock.withLock { recorded } }
    func record(_ value: Value) { lock.withLock { recorded.append(value) } }
}

extension URLRequest {
    /// The values of a query item, in order.
    func query(_ name: String) -> [String] {
        URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == name }.compactMap(\.value) ?? []
    }

    /// The JSON body as a dictionary.
    var jsonBody: [String: Any] {
        (try? JSONSerialization.jsonObject(with: httpBody ?? Data())) as? [String: Any] ?? [:]
    }
}
