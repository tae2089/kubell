import Foundation

/// Lens-style built-in metrics stack: a self-contained Prometheus +
/// kube-state-metrics + node-exporter that the app can install into its own
/// namespace when the cluster has no Prometheus. Everything lives in (or is
/// named after) `alerts-dashboard-metrics`, so `kubectl delete -f` on the same
/// manifest removes it completely, cluster-scoped RBAC included.
public enum MetricsStack {
    public static let namespace = "alerts-dashboard-metrics"
    public static let prometheusService = "prometheus"
    public static let prometheusPort = 9090

    public struct DeploymentStatus: Sendable, Equatable {
        public var readyCount: Int
        public var totalCount: Int

        public var isReady: Bool { totalCount > 0 && readyCount == totalCount }
        public var summary: String { "\(readyCount)/\(totalCount) deployment 준비됨" }
    }

    /// Parses `kubectl get deploy -n <ns> -o json`.
    public static func parseDeploymentStatus(_ data: Data) throws -> DeploymentStatus {
        let list = try JSONDecoder().decode(DeploymentList.self, from: data)
        let ready = list.items.filter { item in
            let replicas = item.status.replicas ?? 0
            let readyReplicas = item.status.readyReplicas ?? 0
            return replicas > 0 && readyReplicas >= replicas
        }
        return DeploymentStatus(readyCount: ready.count, totalCount: list.items.count)
    }

    private struct DeploymentList: Decodable {
        let items: [Item]

        struct Item: Decodable {
            let status: Status
        }

        struct Status: Decodable {
            let replicas: Int?
            let readyReplicas: Int?
        }
    }

    public static let manifest = """
    apiVersion: v1
    kind: Namespace
    metadata:
      name: alerts-dashboard-metrics
    ---
    apiVersion: v1
    kind: ServiceAccount
    metadata:
      name: prometheus
      namespace: alerts-dashboard-metrics
    ---
    apiVersion: rbac.authorization.k8s.io/v1
    kind: ClusterRole
    metadata:
      name: alerts-dashboard-prometheus
    rules:
      - apiGroups: [""]
        resources: ["nodes", "nodes/proxy", "nodes/metrics", "services", "endpoints", "pods"]
        verbs: ["get", "list", "watch"]
      - nonResourceURLs: ["/metrics"]
        verbs: ["get"]
    ---
    apiVersion: rbac.authorization.k8s.io/v1
    kind: ClusterRoleBinding
    metadata:
      name: alerts-dashboard-prometheus
    roleRef:
      apiGroup: rbac.authorization.k8s.io
      kind: ClusterRole
      name: alerts-dashboard-prometheus
    subjects:
      - kind: ServiceAccount
        name: prometheus
        namespace: alerts-dashboard-metrics
    ---
    apiVersion: v1
    kind: ConfigMap
    metadata:
      name: prometheus-config
      namespace: alerts-dashboard-metrics
    data:
      prometheus.yml: |
        global:
          scrape_interval: 30s
        scrape_configs:
          - job_name: prometheus
            static_configs:
              - targets: ["localhost:9090"]
          - job_name: kubernetes-nodes-cadvisor
            scheme: https
            tls_config:
              ca_file: /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
              insecure_skip_verify: true
            bearer_token_file: /var/run/secrets/kubernetes.io/serviceaccount/token
            kubernetes_sd_configs:
              - role: node
            relabel_configs:
              - action: labelmap
                regex: __meta_kubernetes_node_label_(.+)
              - target_label: __address__
                replacement: kubernetes.default.svc:443
              - source_labels: [__meta_kubernetes_node_name]
                regex: (.+)
                target_label: __metrics_path__
                replacement: /api/v1/nodes/$1/proxy/metrics/cadvisor
          - job_name: kubernetes-nodes-kubelet
            scheme: https
            tls_config:
              ca_file: /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
              insecure_skip_verify: true
            bearer_token_file: /var/run/secrets/kubernetes.io/serviceaccount/token
            kubernetes_sd_configs:
              - role: node
            relabel_configs:
              - action: labelmap
                regex: __meta_kubernetes_node_label_(.+)
              - target_label: __address__
                replacement: kubernetes.default.svc:443
              - source_labels: [__meta_kubernetes_node_name]
                regex: (.+)
                target_label: __metrics_path__
                replacement: /api/v1/nodes/$1/proxy/metrics
          - job_name: kube-state-metrics
            static_configs:
              - targets: ["kube-state-metrics.alerts-dashboard-metrics.svc:8080"]
          - job_name: node-exporter
            kubernetes_sd_configs:
              - role: endpoints
                namespaces:
                  names: ["alerts-dashboard-metrics"]
            relabel_configs:
              - source_labels: [__meta_kubernetes_service_name]
                action: keep
                regex: node-exporter
              - source_labels: [__meta_kubernetes_pod_node_name]
                target_label: node
    ---
    apiVersion: apps/v1
    kind: Deployment
    metadata:
      name: prometheus
      namespace: alerts-dashboard-metrics
      labels:
        app: prometheus
    spec:
      replicas: 1
      selector:
        matchLabels:
          app: prometheus
      template:
        metadata:
          labels:
            app: prometheus
        spec:
          serviceAccountName: prometheus
          containers:
            - name: prometheus
              image: prom/prometheus:v2.53.0
              args:
                - --config.file=/etc/prometheus/prometheus.yml
                - --storage.tsdb.path=/prometheus
                - --storage.tsdb.retention.time=12h
              ports:
                - containerPort: 9090
              resources:
                requests:
                  cpu: 100m
                  memory: 256Mi
                limits:
                  memory: 1Gi
              volumeMounts:
                - name: config
                  mountPath: /etc/prometheus
                - name: data
                  mountPath: /prometheus
          volumes:
            - name: config
              configMap:
                name: prometheus-config
            - name: data
              emptyDir: {}
    ---
    apiVersion: v1
    kind: Service
    metadata:
      name: prometheus
      namespace: alerts-dashboard-metrics
      labels:
        app: prometheus
    spec:
      selector:
        app: prometheus
      ports:
        - name: http-web
          port: 9090
          targetPort: 9090
    ---
    apiVersion: v1
    kind: ServiceAccount
    metadata:
      name: kube-state-metrics
      namespace: alerts-dashboard-metrics
    ---
    apiVersion: rbac.authorization.k8s.io/v1
    kind: ClusterRole
    metadata:
      name: alerts-dashboard-kube-state-metrics
    rules:
      - apiGroups: [""]
        resources:
          - configmaps
          - endpoints
          - limitranges
          - namespaces
          - nodes
          - persistentvolumeclaims
          - persistentvolumes
          - pods
          - replicationcontrollers
          - resourcequotas
          - secrets
          - services
        verbs: ["list", "watch"]
      - apiGroups: ["apps"]
        resources: ["daemonsets", "deployments", "replicasets", "statefulsets"]
        verbs: ["list", "watch"]
      - apiGroups: ["batch"]
        resources: ["cronjobs", "jobs"]
        verbs: ["list", "watch"]
      - apiGroups: ["autoscaling"]
        resources: ["horizontalpodautoscalers"]
        verbs: ["list", "watch"]
      - apiGroups: ["networking.k8s.io"]
        resources: ["ingresses", "networkpolicies"]
        verbs: ["list", "watch"]
      - apiGroups: ["storage.k8s.io"]
        resources: ["storageclasses"]
        verbs: ["list", "watch"]
    ---
    apiVersion: rbac.authorization.k8s.io/v1
    kind: ClusterRoleBinding
    metadata:
      name: alerts-dashboard-kube-state-metrics
    roleRef:
      apiGroup: rbac.authorization.k8s.io
      kind: ClusterRole
      name: alerts-dashboard-kube-state-metrics
    subjects:
      - kind: ServiceAccount
        name: kube-state-metrics
        namespace: alerts-dashboard-metrics
    ---
    apiVersion: apps/v1
    kind: Deployment
    metadata:
      name: kube-state-metrics
      namespace: alerts-dashboard-metrics
      labels:
        app: kube-state-metrics
    spec:
      replicas: 1
      selector:
        matchLabels:
          app: kube-state-metrics
      template:
        metadata:
          labels:
            app: kube-state-metrics
        spec:
          serviceAccountName: kube-state-metrics
          containers:
            - name: kube-state-metrics
              image: registry.k8s.io/kube-state-metrics/kube-state-metrics:v2.13.0
              ports:
                - containerPort: 8080
              resources:
                requests:
                  cpu: 20m
                  memory: 64Mi
                limits:
                  memory: 256Mi
    ---
    apiVersion: v1
    kind: Service
    metadata:
      name: kube-state-metrics
      namespace: alerts-dashboard-metrics
      labels:
        app: kube-state-metrics
    spec:
      selector:
        app: kube-state-metrics
      ports:
        - name: http-metrics
          port: 8080
          targetPort: 8080
    ---
    apiVersion: apps/v1
    kind: DaemonSet
    metadata:
      name: node-exporter
      namespace: alerts-dashboard-metrics
      labels:
        app: node-exporter
    spec:
      selector:
        matchLabels:
          app: node-exporter
      template:
        metadata:
          labels:
            app: node-exporter
        spec:
          hostNetwork: true
          hostPID: true
          tolerations:
            - operator: Exists
          containers:
            - name: node-exporter
              image: quay.io/prometheus/node-exporter:v1.8.1
              args:
                - --path.procfs=/host/proc
                - --path.sysfs=/host/sys
                - --path.rootfs=/host/root
              ports:
                - containerPort: 9100
                  hostPort: 9100
              resources:
                requests:
                  cpu: 20m
                  memory: 32Mi
                limits:
                  memory: 128Mi
              volumeMounts:
                - name: proc
                  mountPath: /host/proc
                  readOnly: true
                - name: sys
                  mountPath: /host/sys
                  readOnly: true
                - name: root
                  mountPath: /host/root
                  readOnly: true
          volumes:
            - name: proc
              hostPath:
                path: /proc
            - name: sys
              hostPath:
                path: /sys
            - name: root
              hostPath:
                path: /
    ---
    apiVersion: v1
    kind: Service
    metadata:
      name: node-exporter
      namespace: alerts-dashboard-metrics
      labels:
        app: node-exporter
    spec:
      clusterIP: None
      selector:
        app: node-exporter
      ports:
        - name: metrics
          port: 9100
          targetPort: 9100
    """
}
