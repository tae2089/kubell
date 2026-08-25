import AlertsCore
import SwiftUI

/// Raycast-style popover: quiet section labels, dense rows, footer actions.
struct MenuBarView: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

            Divider()

            VStack(alignment: .leading, spacing: 1) {
                sectionTitle("클러스터")
                if model.profiles.isEmpty {
                    Text("클러스터 없음 — 대시보드에서 추가")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                } else {
                    ForEach(model.profiles) { profile in
                        clusterRow(profile)
                    }
                }
            }
            .padding(6)

            let unread = model.visibleFiringAlerts.filter { !model.isAcked($0) }
            if !unread.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 1) {
                    HStack {
                        sectionTitle("발화 중")
                        Spacer()
                        Button("전체 읽음") {
                            model.markAllRead()
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 8)
                    }
                    ForEach(unread.sorted { $0.since > $1.since }) { alert in
                        firingRow(alert)
                    }
                }
                .padding(6)
            }

            Divider()

            HStack(spacing: 8) {
                Button("대시보드 열기") {
                    openWindow(id: "dashboard")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(.glassProminent)
                Button {
                    openSettings()
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.glass)
                .help("설정")
                Spacer()
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                }
                .buttonStyle(.glass)
                .help("종료")
            }
            .controlSize(.small)
            .padding(10)
        }
        .frame(width: 320)
    }

    private var header: some View {
        HStack {
            Text("Alerts Dashboard")
                .font(.callout.weight(.semibold))
            Spacer()
            if let last = model.lastPollDate {
                (Text(last, style: .relative) + Text(" 전 확인"))
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            } else {
                Text("폴링 대기")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
    }

    private func clusterRow(_ profile: ClusterProfile) -> some View {
        let attention = model.attentionCount(profileID: profile.id)
        let acked = model.visibleFiringAlerts.count { $0.profileID == profile.id } - attention
        let error = model.connectionErrors[profile.id]
        return HStack(spacing: 8) {
            Circle()
                .fill(dotColor(profile, attention: attention, acked: acked, hasError: error != nil))
                .frame(width: 7, height: 7)
            Text(profile.name)
                .font(.callout)
                .foregroundStyle(profile.isEnabled ? .primary : .secondary)
                .lineLimit(1)
            Spacer()
            Text(statusText(profile, attention: attention, acked: acked, hasError: error != nil))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(statusStyle(profile, attention: attention, hasError: error != nil))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .help(error ?? "")
    }

    /// Unread firing alerts only — marking one read removes it from the
    /// popover; acked alerts stay visible (dimmed) in the dashboard.
    private func firingRow(_ alert: FiringAlert) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "flame.fill")
                .font(.caption)
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 1) {
                Text(alert.ruleName)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(AlertPresentation.subject(labels: alert.labels, value: alert.value))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text(alert.profileName)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Button {
                model.toggleAck(alert)
            } label: {
                Image(systemName: "checkmark.circle")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("읽음")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .help(AlertPresentation.detail(labels: alert.labels, value: alert.value))
    }

    private func dotColor(_ profile: ClusterProfile, attention: Int, acked: Int, hasError: Bool) -> Color {
        if !profile.isEnabled { return .gray }
        if hasError { return .orange }
        if attention > 0 { return .red }
        return acked > 0 ? .yellow : .green
    }

    private func statusText(_ profile: ClusterProfile, attention: Int, acked: Int, hasError: Bool) -> String {
        if !profile.isEnabled { return "꺼짐" }
        if hasError { return "연결 오류" }
        if attention > 0 { return "\(attention) 발화" }
        return acked > 0 ? "\(acked) 확인됨" : "정상"
    }

    private func statusStyle(_ profile: ClusterProfile, attention: Int, hasError: Bool) -> some ShapeStyle {
        if !profile.isEnabled { return AnyShapeStyle(.tertiary) }
        if hasError { return AnyShapeStyle(.orange) }
        return attention > 0 ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)
    }
}
