import Foundation

/// Suppresses notifications and badge counts for one alert instance
/// (rule + exact label set) of one cluster profile.
public struct Silence: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var profileID: UUID
    public var ruleID: UUID
    public var labels: [String: String]
    /// Absolute expiry; nil means no time limit.
    public var until: Date?
    /// Removed automatically when the alert resolves.
    public var untilResolved: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        profileID: UUID,
        ruleID: UUID,
        labels: [String: String],
        until: Date? = nil,
        untilResolved: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.profileID = profileID
        self.ruleID = ruleID
        self.labels = labels
        self.until = until
        self.untilResolved = untilResolved
        self.createdAt = createdAt
    }

    public func matches(profileID: UUID, ruleID: UUID, labels: [String: String]) -> Bool {
        self.profileID == profileID && self.ruleID == ruleID && self.labels == labels
    }

    public func isActive(at now: Date) -> Bool {
        until.map { $0 > now } ?? true
    }
}

/// Everything the user decided about live alerts: which ones are acknowledged
/// and which ones are silenced.
public struct TriageState: Codable, Equatable, Sendable {
    /// Stable alert-instance keys ("profileID|ruleID|labels") the user marked as seen.
    public var ackedKeys: Set<String>
    public var silences: [Silence]

    public init(ackedKeys: Set<String> = [], silences: [Silence] = []) {
        self.ackedKeys = ackedKeys
        self.silences = silences
    }

    public func isSilenced(profileID: UUID, ruleID: UUID, labels: [String: String], at now: Date) -> Bool {
        silences.contains { $0.isActive(at: now) && $0.matches(profileID: profileID, ruleID: ruleID, labels: labels) }
    }

    public mutating func pruneExpired(at now: Date) {
        silences.removeAll { !$0.isActive(at: now) }
    }

    /// Cleanup when an alert resolves: its ack is spent, and its
    /// until-resolved silences have served their purpose.
    public mutating func alertResolved(profileID: UUID, ruleID: UUID, labels: [String: String], ackKey: String) {
        ackedKeys.remove(ackKey)
        silences.removeAll { $0.untilResolved && $0.matches(profileID: profileID, ruleID: ruleID, labels: labels) }
    }
}

/// Persists triage state as pretty-printed JSON at a fixed file location.
public struct TriageStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// Default location: ~/Library/Application Support/AlertsDashboard/triage.json
    public static func defaultStore() -> TriageStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return TriageStore(fileURL: base.appendingPathComponent("AlertsDashboard/triage.json"))
    }

    public func load() throws -> TriageState {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return TriageState() }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(TriageState.self, from: data)
    }

    public func save(_ state: TriageState) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(state).write(to: fileURL, options: .atomic)
    }
}
