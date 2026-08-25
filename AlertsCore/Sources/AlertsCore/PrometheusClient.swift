import Foundation

public enum PrometheusError: Error, Equatable, Sendable {
    case queryFailed(String)
    case malformedResponse
    case httpError(statusCode: Int)
}

/// Decodes Prometheus HTTP API responses (`/api/v1/query`).
public enum PrometheusResponseParser {
    public static func parseInstantQuery(_ data: Data) throws -> [Sample] {
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)

        guard envelope.status == "success" else {
            let type = envelope.errorType ?? "unknown"
            let message = envelope.error ?? "no error message"
            throw PrometheusError.queryFailed("\(type): \(message)")
        }
        guard let payload = envelope.data else {
            throw PrometheusError.malformedResponse
        }

        switch payload {
        case .vector(let entries):
            return entries.compactMap { entry in
                guard let value = Double(entry.value.text), value.isFinite else { return nil }
                return Sample(
                    labels: entry.metric,
                    value: value,
                    timestamp: Date(timeIntervalSince1970: entry.value.timestamp)
                )
            }
        case .scalar(let point):
            guard let value = Double(point.text), value.isFinite else { return [] }
            return [Sample(labels: [:], value: value, timestamp: Date(timeIntervalSince1970: point.timestamp))]
        }
    }

    private struct Envelope: Decodable {
        let status: String
        let data: Payload?
        let errorType: String?
        let error: String?
    }

    private enum Payload: Decodable {
        case vector([VectorEntry])
        case scalar(ValuePoint)

        enum CodingKeys: String, CodingKey {
            case resultType, result
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let resultType = try container.decode(String.self, forKey: .resultType)
            switch resultType {
            case "vector":
                self = .vector(try container.decode([VectorEntry].self, forKey: .result))
            case "scalar":
                self = .scalar(try container.decode(ValuePoint.self, forKey: .result))
            default:
                throw PrometheusError.queryFailed("unsupported resultType: \(resultType)")
            }
        }
    }

    private struct VectorEntry: Decodable {
        let metric: [String: String]
        let value: ValuePoint
    }

    /// Prometheus encodes a point as `[<unix seconds>, "<value string>"]`.
    private struct ValuePoint: Decodable {
        let timestamp: TimeInterval
        let text: String

        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            timestamp = try container.decode(TimeInterval.self)
            text = try container.decode(String.self)
        }
    }
}

/// Runs instant queries against a Prometheus server over HTTP.
public protocol PrometheusQuerying: Sendable {
    func instantQuery(_ query: String) async throws -> [Sample]
}

public struct PrometheusClient: PrometheusQuerying {
    public let baseURL: URL
    private let session: URLSession

    public init(baseURL: URL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    public func instantQuery(_ query: String) async throws -> [Sample] {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("api/v1/query"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "query", value: query)]
        guard let url = components?.url else {
            throw PrometheusError.malformedResponse
        }

        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            // Prometheus returns a JSON error body on 4xx; prefer its message.
            if let samples = try? PrometheusResponseParser.parseInstantQuery(data) {
                return samples
            }
            if let parsedError = try? JSONDecoder().decode(ErrorBody.self, from: data),
               let message = parsedError.error {
                throw PrometheusError.queryFailed(message)
            }
            throw PrometheusError.httpError(statusCode: http.statusCode)
        }
        return try PrometheusResponseParser.parseInstantQuery(data)
    }

    private struct ErrorBody: Decodable {
        let error: String?
    }
}
