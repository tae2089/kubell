import Foundation

/// Pure helpers for driving `kubectl proxy` and building service-proxy URLs.
/// Process management lives in the app layer; everything here is testable.
public enum KubectlProxy {
    /// Extracts the local port from kubectl proxy's startup line,
    /// e.g. "Starting to serve on 127.0.0.1:52345".
    public static func parsePort(fromOutput output: String) -> Int? {
        guard let range = output.range(of: "Starting to serve on ") else { return nil }
        let rest = output[range.upperBound...]
        guard let colon = rest.lastIndex(of: ":") else { return nil }
        let digits = rest[rest.index(after: colon)...].prefix { $0.isNumber }
        return Int(digits)
    }

    /// Kubernetes API server path that proxies to a service:
    /// /api/v1/namespaces/<ns>/services/<name>:<port>/proxy
    public static func serviceProxyURL(
        localPort: Int,
        namespace: String,
        service: String,
        servicePort: Int
    ) -> URL {
        URL(string: "http://127.0.0.1:\(localPort)/api/v1/namespaces/\(namespace)/services/\(service):\(servicePort)/proxy")!
    }
}

/// One Prometheus-looking service found in the cluster.
public struct PrometheusServiceCandidate: Equatable, Sendable {
    public var namespace: String
    public var service: String
    public var port: Int

    public init(namespace: String, service: String, port: Int) {
        self.namespace = namespace
        self.service = service
        self.port = port
    }
}

/// Finds Prometheus services in `kubectl get svc -A -o json` output,
/// the same way Lens-style auto-detection works: match by well-known names.
public enum PrometheusServiceDetector {
    /// Names that contain "prometheus" but are scrape targets or controllers,
    /// not a queryable Prometheus server.
    private static let excludedNameParts = ["alertmanager", "exporter", "kubelet", "operator"]

    public static func candidates(fromServiceListJSON data: Data) throws -> [PrometheusServiceCandidate] {
        let list = try JSONDecoder().decode(ServiceList.self, from: data)

        let matches = list.items.compactMap { item -> PrometheusServiceCandidate? in
            let name = item.metadata.name.lowercased()
            guard name.contains("prometheus"),
                  !excludedNameParts.contains(where: name.contains)
            else { return nil }
            guard let port = pickPort(from: item.spec?.ports ?? []) else { return nil }
            return PrometheusServiceCandidate(
                namespace: item.metadata.namespace,
                service: item.metadata.name,
                port: port
            )
        }
        // Stable sort: likeliest real server first.
        return matches.enumerated()
            .sorted { (score($0.element), $1.offset) > (score($1.element), $0.offset) }
            .map(\.element)
    }

    private static func score(_ candidate: PrometheusServiceCandidate) -> Int {
        var score = 0
        if candidate.port == 9090 { score += 4 }
        let name = candidate.service.lowercased()
        if name == "prometheus" || name == "prometheus-operated" || name.hasSuffix("-server") {
            score += 2
        }
        return score
    }

    private static func pickPort(from ports: [ServicePort]) -> Int? {
        if let standard = ports.first(where: { $0.port == 9090 }) { return standard.port }
        if let web = ports.first(where: { ($0.name ?? "").lowercased().contains("web") }) { return web.port }
        return ports.first?.port
    }

    private struct ServiceList: Decodable {
        let items: [Item]
    }

    private struct Item: Decodable {
        let metadata: Metadata
        let spec: Spec?
    }

    private struct Metadata: Decodable {
        let name: String
        let namespace: String
    }

    // ExternalName/headless services can omit ports entirely.
    private struct Spec: Decodable {
        let ports: [ServicePort]?
    }

    private struct ServicePort: Decodable {
        let port: Int
        let name: String?
    }
}
