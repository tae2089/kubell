import Foundation
import Testing
@testable import AlertsCore

struct RuleStoreTests {
    private func makeTempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("rulestore-tests-\(UUID().uuidString)")
            .appendingPathComponent("rules.json")
    }

    @Test func savesAndLoadsRulesRoundTrip() throws {
        let file = makeTempFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = RuleStore(fileURL: file)

        let rules = [
            AlertRule(name: "High CPU", query: "cpu > 80", comparison: .greaterThan, threshold: 80, forDuration: 300),
            AlertRule(name: "Pod down", query: "up", comparison: .lessThan, threshold: 1),
        ]
        try store.save(rules)

        let loaded = try store.load()
        #expect(loaded == rules)
    }

    @Test func loadReturnsEmptyWhenFileDoesNotExist() throws {
        let store = RuleStore(fileURL: makeTempFile())
        #expect(try store.load() == [])
    }
}
