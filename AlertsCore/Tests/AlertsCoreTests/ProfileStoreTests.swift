import Foundation
import Testing

@testable import AlertsCore

@Suite("ClusterProfile")
struct ClusterProfileTests {
    @Test("round-trips through JSON")
    func codableRoundTrip() throws {
        let profile = ClusterProfile(
            name: "prod",
            isEnabled: false,
            connectionMode: .kubeProxy,
            prometheusURLString: "http://localhost:9090",
            kubeContext: "gke_prod",
            kubeNamespace: "monitoring",
            kubeService: "prometheus",
            kubeServicePort: 9091,
            rules: [
                AlertRule(name: "cpu", query: "up", comparison: .greaterThan, threshold: 1)
            ]
        )
        let data = try JSONEncoder().encode(profile)
        let decoded = try JSONDecoder().decode(ClusterProfile.self, from: data)
        #expect(decoded == profile)
    }

    @Test("decodes with missing optional fields using defaults")
    func decodesLegacyShape() throws {
        let json = """
        {"id":"7F9C24E8-3B9D-4E42-9A1B-2C5D6E7F8A9B","name":"only-name"}
        """
        let decoded = try JSONDecoder().decode(ClusterProfile.self, from: Data(json.utf8))
        #expect(decoded.name == "only-name")
        #expect(decoded.isEnabled == true)
        #expect(decoded.connectionMode == .direct)
        #expect(decoded.kubeServicePort == 9090)
        #expect(decoded.rules.isEmpty)
    }
}

@Suite("ProfileStore")
struct ProfileStoreTests {
    private func temporaryStore() -> ProfileStore {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("profile-store-tests-\(UUID().uuidString)/profiles.json")
        return ProfileStore(fileURL: url)
    }

    @Test("missing file loads as empty list")
    func missingFileLoadsEmpty() throws {
        #expect(try temporaryStore().load().isEmpty)
    }

    @Test("saves and reloads profiles")
    func saveAndReload() throws {
        let store = temporaryStore()
        let profiles = [
            ClusterProfile(name: "a", rules: [
                AlertRule(name: "r", query: "up", comparison: .lessThan, threshold: 1)
            ]),
            ClusterProfile(name: "b", connectionMode: .kubeProxy),
        ]
        try store.save(profiles)
        #expect(try store.load() == profiles)
    }
}
