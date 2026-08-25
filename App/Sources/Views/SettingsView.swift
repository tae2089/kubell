import AlertsCore
import ServiceManagement
import SwiftUI

/// Global settings only. Per-cluster connection lives in the profile editor
/// (dashboard sidebar → 클러스터 편집).
struct SettingsView: View {
    @Bindable var model: AppModel

    @State private var draft = GlobalSettings()
    @State private var didLoadDraft = false
    @State private var launchAtLogin = false
    @State private var launchAtLoginError: String?

    private var hasUnappliedChanges: Bool { draft != model.settings }

    var body: some View {
        Form {
            Section {
                Toggle("로그인 시 자동 실행", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        setLaunchAtLogin(enabled)
                    }
                if let launchAtLoginError {
                    Label(launchAtLoginError, systemImage: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("일반")
            } footer: {
                Text("현재 실행 중인 앱 위치를 로그인 항목으로 등록함. 앱을 옮기면 토글을 껐다 켜서 다시 등록.")
            }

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
        .frame(width: 460, height: 380)
        .onAppear {
            guard !didLoadDraft else { return }
            didLoadDraft = true
            draft = model.settings
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        // onAppear sync and error rollback also flip the binding; skip when
        // the system state already matches so those don't re-register.
        guard enabled != (SMAppService.mainApp.status == .enabled) else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
            launchAtLogin = SMAppService.mainApp.status == .enabled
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
