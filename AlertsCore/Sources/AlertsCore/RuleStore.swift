import Foundation

/// Persists alert rules as pretty-printed JSON at a fixed file location.
public struct RuleStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// Default location: ~/Library/Application Support/AlertsDashboard/rules.json
    public static func defaultStore() -> RuleStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return RuleStore(fileURL: base.appendingPathComponent("AlertsDashboard/rules.json"))
    }

    public func load() throws -> [AlertRule] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode([AlertRule].self, from: data)
    }

    public func save(_ rules: [AlertRule]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(rules).write(to: fileURL, options: .atomic)
    }
}
