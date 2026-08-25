import Foundation

/// Result of evaluating every enabled rule once.
public struct EvaluationOutcome: Sendable {
    public var events: [AlertEvent]
    public var samples: [UUID: [Sample]]
    public var errors: [UUID: String]

    public init(events: [AlertEvent] = [], samples: [UUID: [Sample]] = [:], errors: [UUID: String] = [:]) {
        self.events = events
        self.samples = samples
        self.errors = errors
    }
}

/// Owns the rule engine state and runs one evaluation pass over all rules.
/// Periodic scheduling is the caller's job; this actor only knows how to
/// evaluate "now", so tests can drive time explicitly.
public actor AlertMonitor {
    private let client: PrometheusQuerying
    private var engine = RuleEngine()

    public init(client: PrometheusQuerying) {
        self.client = client
    }

    public func evaluateOnce(rules: [AlertRule], at now: Date = Date()) async -> EvaluationOutcome {
        var outcome = EvaluationOutcome()

        for rule in rules where rule.isEnabled {
            do {
                let samples = try await client.instantQuery(rule.query)
                outcome.samples[rule.id] = samples
                outcome.events += engine.evaluate(rule: rule, samples: samples, at: now)
            } catch {
                outcome.errors[rule.id] = String(describing: error)
            }
        }
        return outcome
    }

    public func currentStates(for ruleID: UUID) -> [SeriesKey: AlertState]? {
        engine.currentStates(for: ruleID)
    }
}
