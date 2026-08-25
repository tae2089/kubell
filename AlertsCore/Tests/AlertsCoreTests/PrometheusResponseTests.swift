import Foundation
import Testing
@testable import AlertsCore

struct PrometheusResponseTests {
    @Test func decodesVectorResultIntoSamples() throws {
        let json = """
        {
          "status": "success",
          "data": {
            "resultType": "vector",
            "result": [
              {
                "metric": {"__name__": "cpu_usage_percent", "pod": "api-0"},
                "value": [1724567890.123, "95.5"]
              },
              {
                "metric": {"__name__": "cpu_usage_percent", "pod": "api-1"},
                "value": [1724567890.123, "40"]
              }
            ]
          }
        }
        """

        let samples = try PrometheusResponseParser.parseInstantQuery(Data(json.utf8))

        #expect(samples.count == 2)
        #expect(samples[0].labels == ["__name__": "cpu_usage_percent", "pod": "api-0"])
        #expect(samples[0].value == 95.5)
        #expect(samples[0].timestamp == Date(timeIntervalSince1970: 1724567890.123))
        #expect(samples[1].value == 40)
    }

    @Test func decodesScalarResultIntoSingleSample() throws {
        let json = """
        {
          "status": "success",
          "data": {
            "resultType": "scalar",
            "result": [1724567890, "3.14"]
          }
        }
        """

        let samples = try PrometheusResponseParser.parseInstantQuery(Data(json.utf8))

        #expect(samples.count == 1)
        #expect(samples[0].labels.isEmpty)
        #expect(samples[0].value == 3.14)
    }

    @Test func throwsOnErrorStatusWithServerMessage() {
        let json = """
        {
          "status": "error",
          "errorType": "bad_data",
          "error": "invalid parameter \\"query\\": 1:6: parse error"
        }
        """

        #expect {
            try PrometheusResponseParser.parseInstantQuery(Data(json.utf8))
        } throws: { error in
            guard case PrometheusError.queryFailed(let message) = error else { return false }
            return message.contains("parse error")
        }
    }

    @Test func skipsNonNumericValuesLikeNaN() throws {
        let json = """
        {
          "status": "success",
          "data": {
            "resultType": "vector",
            "result": [
              {"metric": {"pod": "api-0"}, "value": [1724567890, "NaN"]},
              {"metric": {"pod": "api-1"}, "value": [1724567890, "12"]}
            ]
          }
        }
        """

        let samples = try PrometheusResponseParser.parseInstantQuery(Data(json.utf8))

        #expect(samples.count == 1)
        #expect(samples[0].labels == ["pod": "api-1"])
    }
}
