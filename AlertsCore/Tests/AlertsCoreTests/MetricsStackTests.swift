import Foundation
import Testing
@testable import AlertsCore

struct MetricsStackTests {
    @Test func manifestTargetsTheDedicatedNamespaceConsistently() {
        #expect(MetricsStack.namespace == "alerts-dashboard-metrics")
        #expect(MetricsStack.manifest.contains("name: \(MetricsStack.namespace)"))
        #expect(MetricsStack.manifest.contains("namespace: \(MetricsStack.namespace)"))
        // The service the app will query must exist in the manifest.
        #expect(MetricsStack.manifest.contains("name: \(MetricsStack.prometheusService)"))
        #expect(MetricsStack.manifest.contains("port: \(MetricsStack.prometheusPort)"))
    }

    @Test func readyWhenAllDeploymentsHaveReadyReplicas() throws {
        let json = """
        {"items": [
          {"metadata": {"name": "prometheus"}, "status": {"readyReplicas": 1, "replicas": 1}},
          {"metadata": {"name": "kube-state-metrics"}, "status": {"readyReplicas": 1, "replicas": 1}}
        ]}
        """
        let status = try MetricsStack.parseDeploymentStatus(Data(json.utf8))
        #expect(status.isReady)
        #expect(status.summary.contains("2/2"))
    }

    @Test func notReadyWhileDeploymentsAreStarting() throws {
        let json = """
        {"items": [
          {"metadata": {"name": "prometheus"}, "status": {"replicas": 1}},
          {"metadata": {"name": "kube-state-metrics"}, "status": {"readyReplicas": 1, "replicas": 1}}
        ]}
        """
        let status = try MetricsStack.parseDeploymentStatus(Data(json.utf8))
        #expect(!status.isReady)
        #expect(status.summary.contains("1/2"))
    }

    @Test func notReadyWhenNothingInstalled() throws {
        let status = try MetricsStack.parseDeploymentStatus(Data("{\"items\": []}".utf8))
        #expect(!status.isReady)
    }
}
