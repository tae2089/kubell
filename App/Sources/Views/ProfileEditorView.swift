import AlertsCore
import SwiftUI

/// Sheet for creating or editing one cluster profile: name, connection,
/// Prometheus auto-detection, and the built-in metrics stack.
struct ProfileEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let model: AppModel
    private let isNew: Bool

    @State private var draft: ClusterProfile
    @State private var detectionMessage: String?
    @State private var isDetecting = false
    @State private var stackMessage: String?
    @State private var isStackBusy = false
    @State private var showInstallConfirm = false
    @State private var showUninstallConfirm = false

    init(model: AppModel, profile: ClusterProfile?) {
        self.model = model
        self.isNew = profile == nil
        _draft = State(initialValue: profile ?? ClusterProfile(name: "", connectionMode: .kubeProxy))
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Form {
                Section("이름") {
                    // HStack keeps the grouped form from treating this as a
                    // label/value row (which right-aligns the text).
                    HStack {
                        TextField("", text: $draft.name, prompt: Text("prod-cluster"))
                            .textFieldStyle(.plain)
                    }
                    Toggle("감시 활성화", isOn: $draft.isEnabled)
                }

                connectionSection

                if draft.connectionMode == .kubeProxy {
                    kubernetesSection
                    metricsStackSection
                }

            }
            .formStyle(.grouped)

            footerBar
        }
        .frame(width: 540, height: draft.connectionMode == .kubeProxy ? 640 : 420)
    }

    private var header: some View {
        HStack {
            Image(systemName: isNew ? "plus.circle.fill" : "pencil.circle.fill")
                .font(.title2)
                .foregroundStyle(.tint)
            Text(isNew ? "새 클러스터" : "클러스터 편집")
                .font(.title3.weight(.semibold))
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - Sections

    private var connectionSection: some View {
        Section {
            Picker("연결 방식", selection: $draft.connectionMode) {
                ForEach(ConnectionMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if draft.connectionMode == .direct {
                LabeledContent("Prometheus URL") {
                    TextField("", text: $draft.prometheusURLString, prompt: Text("http://localhost:9090"))
                        .multilineTextAlignment(.trailing)
                }

                if URL(string: draft.prometheusURLString)?.scheme == nil, !draft.prometheusURLString.isEmpty {
                    Label("URL에 http:// 또는 https://가 필요함", systemImage: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        } header: {
            Text("연결")
        } footer: {
            if draft.connectionMode == .direct {
                Text("포트포워딩 예: kubectl port-forward -n monitoring svc/prometheus 9090:9090")
            } else {
                Text("앱이 kubectl proxy를 직접 띄워서 API 서버 경유로 쿼리함. 포트포워딩 불필요.")
            }
        }
    }

    private var kubernetesSection: some View {
        Section("Kubernetes") {
            LabeledContent("컨텍스트") {
                TextField("", text: $draft.kubeContext, prompt: Text("현재 컨텍스트"))
                    .multilineTextAlignment(.trailing)
            }
            LabeledContent("네임스페이스") {
                TextField("", text: $draft.kubeNamespace, prompt: Text("monitoring"))
                    .multilineTextAlignment(.trailing)
            }
            LabeledContent("서비스") {
                TextField("", text: $draft.kubeService, prompt: Text("prometheus-server"))
                    .multilineTextAlignment(.trailing)
            }
            LabeledContent("서비스 포트") {
                TextField("", value: $draft.kubeServicePort, format: .number.grouping(.never))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 80)
            }

            HStack {
                Button {
                    detect()
                } label: {
                    Label("Prometheus 자동 탐지", systemImage: "sparkle.magnifyingglass")
                }
                .buttonStyle(.glass)
                .disabled(isDetecting)

                if isDetecting {
                    ProgressView().controlSize(.small)
                }
                Spacer()
            }

            if let detectionMessage {
                Text(detectionMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var metricsStackSection: some View {
        Section {
            HStack {
                Button {
                    showInstallConfirm = true
                } label: {
                    Label("내장 Prometheus 설치", systemImage: "shippingbox")
                }
                .buttonStyle(.glass)
                .disabled(isStackBusy)

                Button(role: .destructive) {
                    showUninstallConfirm = true
                } label: {
                    Label("제거", systemImage: "trash")
                }
                .buttonStyle(.glass)
                .disabled(isStackBusy)

                if isStackBusy {
                    ProgressView().controlSize(.small)
                }
                Spacer()
            }

            if let stackMessage {
                Text(stackMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("내장 메트릭 스택")
        } footer: {
            Text("클러스터에 Prometheus가 없으면 앱 전용 수집기(Prometheus + kube-state-metrics + node-exporter)를 \(MetricsStack.namespace) 네임스페이스에 설치함. 제거 버튼으로 전부 되돌릴 수 있음.")
        }
        .confirmationDialog("클러스터에 메트릭 스택을 설치합니다", isPresented: $showInstallConfirm) {
            Button("설치") { install() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("컨텍스트 \(contextLabel)의 네임스페이스 \(MetricsStack.namespace)에 Prometheus, kube-state-metrics, node-exporter를 배포.")
        }
        .confirmationDialog("내장 메트릭 스택을 삭제합니다", isPresented: $showUninstallConfirm) {
            Button("제거", role: .destructive) { uninstall() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("컨텍스트 \(contextLabel)에서 네임스페이스 \(MetricsStack.namespace)와 관련 권한이 모두 삭제됨.")
        }
    }

    private var contextLabel: String {
        draft.kubeContext.isEmpty ? "(현재 컨텍스트)" : draft.kubeContext
    }

    private var footerBar: some View {
        HStack {
            if !isValid {
                Text("이름을 입력하세요")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("취소") { dismiss() }
                .buttonStyle(.glass)
                .keyboardShortcut(.cancelAction)
            Button("저장") { save() }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private var isValid: Bool {
        !draft.name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    // MARK: - Actions

    private func save() {
        var profile = draft
        profile.name = profile.name.trimmingCharacters(in: .whitespaces)
        model.saveProfile(profile)
        dismiss()
    }

    private func detect() {
        isDetecting = true
        detectionMessage = nil
        Task {
            let (message, candidate) = await model.detectPrometheusService(context: draft.kubeContext)
            if let candidate {
                draft.kubeNamespace = candidate.namespace
                draft.kubeService = candidate.service
                draft.kubeServicePort = candidate.port
            }
            detectionMessage = message
            isDetecting = false
        }
    }

    private func install() {
        isStackBusy = true
        stackMessage = nil
        Task {
            let (message, installed) = await model.installMetricsStack(context: draft.kubeContext)
            if installed {
                draft.connectionMode = .kubeProxy
                draft.kubeNamespace = MetricsStack.namespace
                draft.kubeService = MetricsStack.prometheusService
                draft.kubeServicePort = MetricsStack.prometheusPort
            }
            stackMessage = message
            isStackBusy = false
        }
    }

    private func uninstall() {
        isStackBusy = true
        stackMessage = nil
        Task {
            stackMessage = await model.uninstallMetricsStack(context: draft.kubeContext)
            isStackBusy = false
        }
    }
}
