import Foundation
import Testing
@testable import AlertsCore

private struct MockClient: PrometheusQuerying {
    var samplesByQuery: [String: [Sample]] = [:]
    var failingQueries: Set<String> = []

    func instantQuery(_ query: String) async throws -> [Sample] {
        if failingQueries.contains(query) {
            throw PrometheusError.queryFailed("mock failure")
        }
        return samplesByQuery[query] ?? []
    }
}

struct AlertMonitorTests {
    @Test func evaluatesAllRulesAndReturnsEvents() async {
        let now = Date(timeIntervalSince1970: 1_000)
        let client = MockClient(samplesByQuery: [
            "cpu_usage": [Sample(labels: ["pod": "api-0"], value: 95, timestamp: now)],
            "mem_usage": [Sample(labels: ["pod": "api-0"], value: 10, timestamp: now)],
        ])
        let monitor = AlertMonitor(client: client)
        let rules = [
            AlertRule(name: "High CPU", query: "cpu_usage", comparison: .greaterThan, threshold: 80),
            AlertRule(name: "High Mem", query: "mem_usage", comparison: .greaterThan, threshold: 80),
        ]

        let outcome = await monitor.evaluateOnce(rules: rules, at: now)

        #expect(outcome.events.count == 1)
        #expect(outcome.events.first?.ruleName == "High CPU")
    }

    @Test func failingQueryIsIsolatedAndReportedPerRule() async {
        let now = Date(timeIntervalSince1970: 1_000)
        let client = MockClient(
            samplesByQuery: ["cpu_usage": [Sample(labels: [:], value: 95, timestamp: now)]],
            failingQueries: ["broken_query"]
        )
        let monitor = AlertMonitor(client: client)
        let broken = AlertRule(name: "Broken", query: "broken_query", comparison: .greaterThan, threshold: 1)
        let healthy = AlertRule(name: "High CPU", query: "cpu_usage", comparison: .greaterThan, threshold: 80)

        let outcome = await monitor.evaluateOnce(rules: [broken, healthy], at: now)

        #expect(outcome.events.count == 1, "healthy rule must still evaluate")
        #expect(outcome.errors[broken.id] != nil)
        #expect(outcome.errors[healthy.id] == nil)
    }

    @Test func latestSamplesAreKeptPerRuleForDashboard() async {
        let now = Date(timeIntervalSince1970: 1_000)
        let samples = [Sample(labels: ["pod": "api-0"], value: 42, timestamp: now)]
        let client = MockClient(samplesByQuery: ["cpu_usage": samples])
        let monitor = AlertMonitor(client: client)
        let rule = AlertRule(name: "CPU", query: "cpu_usage", comparison: .greaterThan, threshold: 80)

        let outcome = await monitor.evaluateOnce(rules: [rule], at: now)

        #expect(outcome.samples[rule.id] == samples)
    }

    @Test func firingStateSurvivesAcrossEvaluations() async {
        let now = Date(timeIntervalSince1970: 1_000)
        let client = MockClient(samplesByQuery: [
            "cpu_usage": [Sample(labels: ["pod": "api-0"], value: 95, timestamp: now)]
        ])
        let monitor = AlertMonitor(client: client)
        let rule = AlertRule(name: "CPU", query: "cpu_usage", comparison: .greaterThan, threshold: 80)

        let first = await monitor.evaluateOnce(rules: [rule], at: now)
        #expect(first.events.count == 1)

        let second = await monitor.evaluateOnce(rules: [rule], at: now.addingTimeInterval(30))
        #expect(second.events.isEmpty, "still firing, no duplicate notification")
    }
}
