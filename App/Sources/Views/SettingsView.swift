import AlertsCore
import SwiftUI

/// Global settings only. Per-cluster connection lives in the profile editor
/// (dashboard sidebar → 클러스터 편집).
struct SettingsView: View {
    @Bindable var model: AppModel

    @State private var draft = GlobalSettings()
    @State private var didLoadDraft = false

    private var hasUnappliedChanges: Bool { draft != model.settings }

    var body: some View {
        Form {
            Section("폴링") {
                LabeledContent("확인 주기") {
                    HStack(spacing: 8) {
                        Text("\(draft.pollIntervalSeconds)초")
                            .monospacedDigit()
                        Stepper("", value: $draft.pollIntervalSeconds, in: 5...600, step: 5)
                            .labelsHidden()
                    }
                }
            }

            Section {
                LabeledContent("kubectl 경로") {
                    TextField("", text: $draft.kubectlPath, prompt: Text("자동 탐색"))
                        .multilineTextAlignment(.trailing)
                }
            } header: {
                Text("도구")
            } footer: {
                Text("비워두면 /opt/homebrew/bin, /usr/local/bin, /usr/bin 순으로 찾음. 클러스터별 연결 설정은 대시보드에서 클러스터를 우클릭해 편집.")
            }
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .bottom) { applyBar }
        .frame(width: 460, height: 300)
        .onAppear {
            guard !didLoadDraft else { return }
            didLoadDraft = true
            draft = model.settings
        }
    }

    private var applyBar: some View {
        HStack {
            if hasUnappliedChanges {
                Text("적용되지 않은 변경 있음")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("적용") { model.settings = draft }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!hasUnappliedChanges)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }
}
