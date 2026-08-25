import Foundation

/// Turns a raw Prometheus label set into a short human-readable subject,
/// e.g. "default/my-pod-abc · CrashLoopBackOff · 값 1".
enum AlertPresentation {
    /// Scrape plumbing labels that never help a human identify the alert.
    private static let noisyKeys: Set<String> = [
        "__name__", "job", "service", "endpoint", "instance", "uid", "container",
    ]

    static func subject(labels: [String: String], value: Double? = nil) -> String {
        var parts: [String] = []
        var consumed: Set<String> = ["__name__"]

        if let pod = labels["pod"] {
            let namespace = labels["namespace"].map { "\($0)/" } ?? ""
            parts.append(namespace + pod)
            consumed.formUnion(["pod", "namespace"])
        } else if let node = labels["node"] {
            parts.append(node)
            consumed.insert("node")
        } else if let instance = labels["instance"] {
            parts.append(instance)
            consumed.insert("instance")
        } else if let namespace = labels["namespace"] {
            parts.append(namespace)
            consumed.insert("namespace")
        }
        if let reason = labels["reason"] {
            parts.append(reason)
            consumed.insert("reason")
        }

        let rest = labels
            .filter { !consumed.contains($0.key) && !noisyKeys.contains($0.key) }
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
        if parts.isEmpty {
            parts.append(contentsOf: rest)
        } else {
            parts.append(contentsOf: rest.prefix(2))
        }

        if let value {
            parts.append("값 \(value.formatted(.number.precision(.fractionLength(0...2))))")
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    /// Full label dump for tooltips and notification bodies.
    static func detail(labels: [String: String], value: Double? = nil) -> String {
        var lines = labels
            .filter { $0.key != "__name__" }
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
        if let value {
            lines.append("value=\(value.formatted(.number.precision(.fractionLength(0...2))))")
        }
        return lines.joined(separator: "\n")
    }
}
