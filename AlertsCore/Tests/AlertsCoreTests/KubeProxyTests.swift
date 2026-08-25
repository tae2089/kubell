import Foundation
import Testing
@testable import AlertsCore

struct KubeProxyTests {
    @Test func parsesPortFromKubectlProxyStdout() {
        let line = "Starting to serve on 127.0.0.1:52345"
        #expect(KubectlProxy.parsePort(fromOutput: line) == 52345)
    }

    @Test func parsePortReturnsNilForUnrelatedOutput() {
        #expect(KubectlProxy.parsePort(fromOutput: "error: context not found") == nil)
    }

    @Test func buildsServiceProxyBaseURL() {
        let url = KubectlProxy.serviceProxyURL(
            localPort: 8001,
            namespace: "monitoring",
            service: "kube-prometheus-stack-prometheus",
            servicePort: 9090
        )
        #expect(
            url.absoluteString ==
            "http://127.0.0.1:8001/api/v1/namespaces/monitoring/services/kube-prometheus-stack-prometheus:9090/proxy"
        )
    }
}

struct PrometheusServiceDetectorTests {
    private let serviceListJSON = """
    {
      "items": [
        {
          "metadata": {"name": "kube-dns", "namespace": "kube-system", "labels": {}},
          "spec": {"ports": [{"port": 53, "name": "dns"}]}
        },
        {
          "metadata": {
            "name": "kube-prometheus-stack-prometheus",
            "namespace": "monitoring",
            "labels": {"app": "kube-prometheus-stack-prometheus"}
          },
          "spec": {"ports": [{"port": 9090, "name": "http-web"}]}
        },
        {
          "metadata": {
            "name": "prometheus-operated",
            "namespace": "monitoring",
            "labels": {"operated-prometheus": "true"}
          },
          "spec": {"ports": [{"port": 9090, "name": "web"}]}
        },
        {
          "metadata": {"name": "grafana", "namespace": "monitoring", "labels": {}},
          "spec": {"ports": [{"port": 3000, "name": "service"}]}
        }
      ]
    }
    """

    @Test func findsPrometheusCandidatesFromServiceList() throws {
        let candidates = try PrometheusServiceDetector.candidates(fromServiceListJSON: Data(serviceListJSON.utf8))

        #expect(candidates.count == 2)
        #expect(candidates.allSatisfy { $0.namespace == "monitoring" })
        #expect(candidates.allSatisfy { $0.port == 9090 })
        let names = candidates.map(\.service)
        #expect(names.contains("kube-prometheus-stack-prometheus"))
        #expect(names.contains("prometheus-operated"))
    }

    @Test func toleratesServicesWithoutPorts() throws {
        // ExternalName/headless services may have no spec.ports at all.
        let json = """
        {"items": [
          {"metadata": {"name": "ts-external", "namespace": "tailscale"}, "spec": {"type": "ClusterIP"}},
          {"metadata": {"name": "prometheus", "namespace": "monitoring"},
           "spec": {"ports": [{"port": 9090, "name": "web"}]}}
        ]}
        """
        let candidates = try PrometheusServiceDetector.candidates(fromServiceListJSON: Data(json.utf8))
        #expect(candidates == [PrometheusServiceCandidate(namespace: "monitoring", service: "prometheus", port: 9090)])
    }

    @Test func ranksRealServersAboveScrapeTargetsAndHelpers() throws {
        let json = """
        {"items": [
          {"metadata": {"name": "prometheus-coralogix-kubelet", "namespace": "kube-system"},
           "spec": {"ports": [{"port": 10250, "name": "https-metrics"}]}},
          {"metadata": {"name": "node-exporter-prometheus-node-exporter", "namespace": "monitoring"},
           "spec": {"ports": [{"port": 9100, "name": "metrics"}]}},
          {"metadata": {"name": "prometheus-operator", "namespace": "monitoring"},
           "spec": {"ports": [{"port": 8080, "name": "http"}]}},
          {"metadata": {"name": "prometheus-server", "namespace": "monitoring"},
           "spec": {"ports": [{"port": 80, "name": "http"}]}},
          {"metadata": {"name": "prometheus", "namespace": "lens-metrics"},
           "spec": {"ports": [{"port": 9090, "name": "web"}]}}
        ]}
        """
        let candidates = try PrometheusServiceDetector.candidates(fromServiceListJSON: Data(json.utf8))

        let names = candidates.map(\.service)
        #expect(!names.contains("prometheus-coralogix-kubelet"))
        #expect(!names.contains("node-exporter-prometheus-node-exporter"))
        #expect(!names.contains("prometheus-operator"))
        #expect(candidates.first == PrometheusServiceCandidate(namespace: "lens-metrics", service: "prometheus", port: 9090))
        #expect(names.contains("prometheus-server"))
    }

    @Test func returnsEmptyWhenNothingMatches() throws {
        let json = """
        {"items": [{"metadata": {"name": "grafana", "namespace": "monitoring", "labels": {}},
                    "spec": {"ports": [{"port": 3000, "name": "service"}]}}]}
        """
        let candidates = try PrometheusServiceDetector.candidates(fromServiceListJSON: Data(json.utf8))
        #expect(candidates.isEmpty)
    }
}
