import Foundation

/// How a profile reaches its Prometheus.
public enum ConnectionMode: String, Codable, Sendable, CaseIterable {
    case direct
    case kubeProxy
}

/// One monitored cluster: its connection settings plus its own alert rules.
public struct ClusterProfile: Identifiable, Codable, Sendable, Hashable {
    public var id: UUID
    public var name: String
    public var isEnabled: Bool
    public var connectionMode: ConnectionMode
    public var prometheusURLString: String
    public var kubeContext: String
    public var kubeNamespace: String
    public var kubeService: String
    public var kubeServicePort: Int
    public var rules: [AlertRule]

    public init(
        id: UUID = UUID(),
        name: String,
        isEnabled: Bool = true,
        connectionMode: ConnectionMode = .direct,
        prometheusURLString: String = "http://localhost:9090",
        kubeContext: String = "",
        kubeNamespace: String = "",
        kubeService: String = "",
        kubeServicePort: Int = 9090,
        rules: [AlertRule] = []
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.connectionMode = connectionMode
        self.prometheusURLString = prometheusURLString
        self.kubeContext = kubeContext
        self.kubeNamespace = kubeNamespace
        self.kubeService = kubeService
        self.kubeServicePort = kubeServicePort
        self.rules = rules
    }

    // Profiles written by older builds may lack newer fields; default them.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ClusterProfile(name: "")
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? defaults.isEnabled
        connectionMode = try container.decodeIfPresent(ConnectionMode.self, forKey: .connectionMode)
            ?? defaults.connectionMode
        prometheusURLString = try container.decodeIfPresent(String.self, forKey: .prometheusURLString)
            ?? defaults.prometheusURLString
        kubeContext = try container.decodeIfPresent(String.self, forKey: .kubeContext) ?? defaults.kubeContext
        kubeNamespace = try container.decodeIfPresent(String.self, forKey: .kubeNamespace)
            ?? defaults.kubeNamespace
        kubeService = try container.decodeIfPresent(String.self, forKey: .kubeService) ?? defaults.kubeService
        kubeServicePort = try container.decodeIfPresent(Int.self, forKey: .kubeServicePort)
            ?? defaults.kubeServicePort
        rules = try container.decodeIfPresent([AlertRule].self, forKey: .rules) ?? defaults.rules
    }
}

/// Persists cluster profiles as pretty-printed JSON at a fixed file location.
public struct ProfileStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// Default location: ~/Library/Application Support/AlertsDashboard/profiles.json
    public static func defaultStore() -> ProfileStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ProfileStore(fileURL: base.appendingPathComponent("AlertsDashboard/profiles.json"))
    }

    public func load() throws -> [ClusterProfile] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode([ClusterProfile].self, from: data)
    }

    public func save(_ profiles: [ClusterProfile]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(profiles).write(to: fileURL, options: .atomic)
    }
}
