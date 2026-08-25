import Foundation

/// A user-defined alert rule evaluated against Prometheus query results.
public struct AlertRule: Identifiable, Codable, Sendable, Hashable {
    public var id: UUID
    public var name: String
    public var query: String
    public var comparison: Comparison
    public var threshold: Double
    public var forDuration: TimeInterval
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        query: String,
        comparison: Comparison,
        threshold: Double,
        forDuration: TimeInterval = 0,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.query = query
        self.comparison = comparison
        self.threshold = threshold
        self.forDuration = forDuration
        self.isEnabled = isEnabled
    }
}

public enum Comparison: String, Codable, Sendable, CaseIterable {
    case greaterThan = ">"
    case greaterOrEqual = ">="
    case lessThan = "<"
    case lessOrEqual = "<="
    case equal = "=="
    case notEqual = "!="

    public func isViolated(by value: Double, threshold: Double) -> Bool {
        switch self {
        case .greaterThan: value > threshold
        case .greaterOrEqual: value >= threshold
        case .lessThan: value < threshold
        case .lessOrEqual: value <= threshold
        case .equal: value == threshold
        case .notEqual: value != threshold
        }
    }
}

/// One series value from a Prometheus instant query result.
public struct Sample: Sendable, Equatable {
    public var labels: [String: String]
    public var value: Double
    public var timestamp: Date

    public init(labels: [String: String], value: Double, timestamp: Date) {
        self.labels = labels
        self.value = value
        self.timestamp = timestamp
    }
}
