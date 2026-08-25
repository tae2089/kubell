import Foundation
import Testing
@testable import AlertsCore

struct RuleEngineTests {
    private func makeRule(
        comparison: Comparison = .greaterThan,
        threshold: Double = 80,
        forDuration: TimeInterval = 0
    ) -> AlertRule {
        AlertRule(
            id: UUID(),
            name: "High CPU",
            query: "cpu_usage_percent",
            comparison: comparison,
            threshold: threshold,
            forDuration: forDuration,
            isEnabled: true
        )
    }

    @Test func firesImmediatelyWhenThresholdViolatedAndNoDuration() {
        var engine = RuleEngine()
        let rule = makeRule()
        let now = Date(timeIntervalSince1970: 1_000)
        let sample = Sample(labels: ["pod": "api-0"], value: 95, timestamp: now)

        let events = engine.evaluate(rule: rule, samples: [sample], at: now)

        #expect(events.count == 1)
        #expect(events.first?.kind == .fired)
        #expect(events.first?.ruleID == rule.id)
        #expect(events.first?.labels == ["pod": "api-0"])
        #expect(events.first?.value == 95)
    }

    @Test func emitsNothingWhenValueWithinThreshold() {
        var engine = RuleEngine()
        let rule = makeRule()
        let now = Date(timeIntervalSince1970: 1_000)
        let sample = Sample(labels: ["pod": "api-0"], value: 40, timestamp: now)

        let events = engine.evaluate(rule: rule, samples: [sample], at: now)

        #expect(events.isEmpty)
    }

    @Test func waitsForDurationBeforeFiring() {
        var engine = RuleEngine()
        let rule = makeRule(forDuration: 300)
        let start = Date(timeIntervalSince1970: 1_000)

        let first = engine.evaluate(
            rule: rule,
            samples: [Sample(labels: ["pod": "api-0"], value: 95, timestamp: start)],
            at: start
        )
        #expect(first.isEmpty, "violation should stay pending until forDuration elapses")

        let beforeDeadline = start.addingTimeInterval(299)
        let second = engine.evaluate(
            rule: rule,
            samples: [Sample(labels: ["pod": "api-0"], value: 96, timestamp: beforeDeadline)],
            at: beforeDeadline
        )
        #expect(second.isEmpty)

        let afterDeadline = start.addingTimeInterval(300)
        let third = engine.evaluate(
            rule: rule,
            samples: [Sample(labels: ["pod": "api-0"], value: 97, timestamp: afterDeadline)],
            at: afterDeadline
        )
        #expect(third.count == 1)
        #expect(third.first?.kind == .fired)
    }

    @Test func doesNotRepeatFiredEventWhileStillViolating() {
        var engine = RuleEngine()
        let rule = makeRule()
        let start = Date(timeIntervalSince1970: 1_000)

        let first = engine.evaluate(
            rule: rule,
            samples: [Sample(labels: ["pod": "api-0"], value: 95, timestamp: start)],
            at: start
        )
        #expect(first.count == 1)

        let later = start.addingTimeInterval(60)
        let second = engine.evaluate(
            rule: rule,
            samples: [Sample(labels: ["pod": "api-0"], value: 96, timestamp: later)],
            at: later
        )
        #expect(second.isEmpty, "already-firing series must not notify again")
    }

    @Test func resolvesWhenValueReturnsToNormal() {
        var engine = RuleEngine()
        let rule = makeRule()
        let start = Date(timeIntervalSince1970: 1_000)

        _ = engine.evaluate(
            rule: rule,
            samples: [Sample(labels: ["pod": "api-0"], value: 95, timestamp: start)],
            at: start
        )

        let later = start.addingTimeInterval(60)
        let events = engine.evaluate(
            rule: rule,
            samples: [Sample(labels: ["pod": "api-0"], value: 40, timestamp: later)],
            at: later
        )
        #expect(events.count == 1)
        #expect(events.first?.kind == .resolved)
        #expect(events.first?.labels == ["pod": "api-0"])
    }

    @Test func resolvesWhenFiringSeriesDisappearsFromResult() {
        var engine = RuleEngine()
        let rule = makeRule()
        let start = Date(timeIntervalSince1970: 1_000)

        _ = engine.evaluate(
            rule: rule,
            samples: [Sample(labels: ["pod": "api-0"], value: 95, timestamp: start)],
            at: start
        )

        let later = start.addingTimeInterval(60)
        let events = engine.evaluate(rule: rule, samples: [], at: later)
        #expect(events.count == 1)
        #expect(events.first?.kind == .resolved)
    }

    @Test func pendingSeriesResetsWhenValueRecoversBeforeDeadline() {
        var engine = RuleEngine()
        let rule = makeRule(forDuration: 300)
        let start = Date(timeIntervalSince1970: 1_000)

        _ = engine.evaluate(
            rule: rule,
            samples: [Sample(labels: ["pod": "api-0"], value: 95, timestamp: start)],
            at: start
        )

        // Recovers, then violates again: the forDuration clock must restart.
        let recovered = start.addingTimeInterval(100)
        let recoveredEvents = engine.evaluate(
            rule: rule,
            samples: [Sample(labels: ["pod": "api-0"], value: 40, timestamp: recovered)],
            at: recovered
        )
        #expect(recoveredEvents.isEmpty, "pending never fired, so recovery emits nothing")

        let violatesAgain = start.addingTimeInterval(200)
        _ = engine.evaluate(
            rule: rule,
            samples: [Sample(labels: ["pod": "api-0"], value: 95, timestamp: violatesAgain)],
            at: violatesAgain
        )

        // 300s after the ORIGINAL start, but only 100s into the new streak.
        let atOriginalDeadline = start.addingTimeInterval(300)
        let events = engine.evaluate(
            rule: rule,
            samples: [Sample(labels: ["pod": "api-0"], value: 95, timestamp: atOriginalDeadline)],
            at: atOriginalDeadline
        )
        #expect(events.isEmpty, "clock restarted; must not fire from the stale streak")
    }

    @Test func tracksSeriesIndependentlyByLabels() {
        var engine = RuleEngine()
        let rule = makeRule()
        let start = Date(timeIntervalSince1970: 1_000)

        let events = engine.evaluate(
            rule: rule,
            samples: [
                Sample(labels: ["pod": "api-0"], value: 95, timestamp: start),
                Sample(labels: ["pod": "api-1"], value: 40, timestamp: start),
            ],
            at: start
        )
        #expect(events.count == 1)
        #expect(events.first?.labels == ["pod": "api-0"])

        let later = start.addingTimeInterval(60)
        let second = engine.evaluate(
            rule: rule,
            samples: [
                Sample(labels: ["pod": "api-0"], value: 95, timestamp: later),
                Sample(labels: ["pod": "api-1"], value: 99, timestamp: later),
            ],
            at: later
        )
        #expect(second.count == 1)
        #expect(second.first?.kind == .fired)
        #expect(second.first?.labels == ["pod": "api-1"])
    }

    @Test func disabledRuleEmitsNothingAndClearsFiringState() {
        var engine = RuleEngine()
        var rule = makeRule()
        let start = Date(timeIntervalSince1970: 1_000)

        _ = engine.evaluate(
            rule: rule,
            samples: [Sample(labels: ["pod": "api-0"], value: 95, timestamp: start)],
            at: start
        )

        rule.isEnabled = false
        let later = start.addingTimeInterval(60)
        let events = engine.evaluate(
            rule: rule,
            samples: [Sample(labels: ["pod": "api-0"], value: 95, timestamp: later)],
            at: later
        )
        #expect(events.isEmpty)

        // Re-enabling starts fresh: the old firing state must not leak a resolve.
        rule.isEnabled = true
        let evenLater = start.addingTimeInterval(120)
        let reEnabled = engine.evaluate(
            rule: rule,
            samples: [Sample(labels: ["pod": "api-0"], value: 95, timestamp: evenLater)],
            at: evenLater
        )
        #expect(reEnabled.count == 1)
        #expect(reEnabled.first?.kind == .fired)
    }
}
