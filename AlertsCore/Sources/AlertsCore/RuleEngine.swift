import Foundation

public struct AlertEvent: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case fired
        case resolved
    }

    public var kind: Kind
    public var ruleID: UUID
    public var ruleName: String
    public var labels: [String: String]
    public var value: Double?
    public var at: Date
}

public enum AlertState: Sendable, Equatable {
    case pending(since: Date)
    case firing(since: Date)
}

/// Canonical identity for one label set within a rule's query result.
public struct SeriesKey: Hashable, Sendable {
    public let labels: [String: String]

    public init(labels: [String: String]) {
        self.labels = labels
    }
}

/// Evaluates alert rules against query samples and emits fire/resolve events.
///
/// State machine per (rule, series): absent → pending → firing → absent.
/// Events are emitted only on the pending→firing and firing→absent transitions,
/// so a continuously violating series notifies exactly once.
public struct RuleEngine: Sendable {
    private var states: [UUID: [SeriesKey: AlertState]] = [:]

    public init() {}

    public mutating func evaluate(rule: AlertRule, samples: [Sample], at now: Date) -> [AlertEvent] {
        guard rule.isEnabled else {
            states[rule.id] = nil
            return []
        }

        var events: [AlertEvent] = []
        var previous = states[rule.id] ?? [:]
        var next: [SeriesKey: AlertState] = [:]

        for sample in samples {
            let key = SeriesKey(labels: sample.labels)
            let oldState = previous.removeValue(forKey: key)

            guard rule.comparison.isViolated(by: sample.value, threshold: rule.threshold) else {
                if case .firing = oldState {
                    events.append(event(.resolved, rule: rule, sample: sample, at: now))
                }
                continue
            }

            switch oldState {
            case .firing(let since):
                next[key] = .firing(since: since)
            case .pending(let since) where now.timeIntervalSince(since) >= rule.forDuration:
                next[key] = .firing(since: now)
                events.append(event(.fired, rule: rule, sample: sample, at: now))
            case .pending(let since):
                next[key] = .pending(since: since)
            case nil:
                if rule.forDuration <= 0 {
                    next[key] = .firing(since: now)
                    events.append(event(.fired, rule: rule, sample: sample, at: now))
                } else {
                    next[key] = .pending(since: now)
                }
            }
        }

        // Series that were tracked but no longer appear in the result.
        for (key, state) in previous {
            if case .firing = state {
                events.append(
                    AlertEvent(
                        kind: .resolved,
                        ruleID: rule.id,
                        ruleName: rule.name,
                        labels: key.labels,
                        value: nil,
                        at: now
                    )
                )
            }
        }

        states[rule.id] = next.isEmpty ? nil : next
        return events
    }

    /// Current state per series for a rule; nil when nothing is pending or firing.
    public func currentStates(for ruleID: UUID) -> [SeriesKey: AlertState]? {
        states[ruleID]
    }

    private func event(_ kind: AlertEvent.Kind, rule: AlertRule, sample: Sample, at now: Date) -> AlertEvent {
        AlertEvent(
            kind: kind,
            ruleID: rule.id,
            ruleName: rule.name,
            labels: sample.labels,
            value: sample.value,
            at: now
        )
    }
}
