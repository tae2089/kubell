import AlertsCore
import SwiftUI

struct DashboardView: View {
    @Bindable var model: AppModel
    @State private var editingRule: AlertRule?
    @State private var isAddingRule = false
    @State private var editingProfile: ClusterProfile?
    @State private var isAddingProfile = false
    @State private var deletingProfile: ClusterProfile?

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
        } detail: {
            detail
        }
        .sheet(isPresented: $isAddingRule) {
            if let profile = model.selectedProfile {
                RuleEditorView(rule: nil) { model.upsert($0, in: profile.id) }
            }
        }
        .sheet(item: $editingRule) { rule in
            if let profile = model.selectedProfile {
                RuleEditorView(rule: rule) { model.upsert($0, in: profile.id) }
            }
        }
        .sheet(isPresented: $isAddingProfile) {
            ProfileEditorView(model: model, profile: nil)
        }
        .sheet(item: $editingProfile) { profile in
            ProfileEditorView(model: model, profile: profile)
        }
        .confirmationDialog(
            "클러스터 \"\(deletingProfile?.name ?? "")\" 삭제",
            isPresented: Binding(
                get: { deletingProfile != nil },
                set: { if !$0 { deletingProfile = nil } }
            )
        ) {
            Button("삭제", role: .destructive) {
                if let profile = deletingProfile {
                    model.deleteProfile(profile.id)
                }
                deletingProfile = nil
            }
            Button("취소", role: .cancel) { deletingProfile = nil }
        } message: {
            Text("이 클러스터의 rule \(deletingProfile?.rules.count ?? 0)개도 함께 삭제됨.")
        }
    }

    // MARK: - Sidebar (clusters, Lens-style rows)

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $model.selectedProfileID) {
                Section("클러스터") {
                    ForEach(model.profiles) { profile in
                        ProfileRow(
                            profile: profile,
                            firingCount: model.attentionCount(profileID: profile.id),
                            connectionError: model.connectionErrors[profile.id]
                        )
                        .tag(profile.id)
                        .contextMenu {
                            Button("편집") { editingProfile = profile }
                            Button(profile.isEnabled ? "감시 끄기" : "감시 켜기") {
                                model.setProfileEnabled(profile.id, enabled: !profile.isEnabled)
                            }
                            Divider()
                            Button("삭제", role: .destructive) { deletingProfile = profile }
                        }
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            Button {
                isAddingProfile = true
            } label: {
                Label("클러스터 추가", systemImage: "plus")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    // MARK: - Detail (status bar + rules + events)

    @ViewBuilder
    private var detail: some View {
        if let profile = model.selectedProfile {
            VStack(spacing: 0) {
                statusBar(profile)
                Divider()

                if let storeError = model.storeError {
                    banner(storeError, color: .red)
                }
                if let connectionError = model.connectionErrors[profile.id] {
                    banner(connectionError, color: .orange)
                }
                if !profile.isEnabled {
                    banner("이 클러스터는 감시가 꺼져 있음", color: .gray)
                }

                HSplitView {
                    rulesPane(profile)
                        .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                    eventsPane(profile)
                        .frame(minWidth: 230, maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(profile.name)
            .toolbar {
                ToolbarItem {
                    Button {
                        editingProfile = profile
                    } label: {
                        Label("클러스터 설정", systemImage: "slider.horizontal.3")
                    }
                }
                ToolbarItem {
                    Button {
                        isAddingRule = true
                    } label: {
                        Label("Rule 추가", systemImage: "plus")
                    }
                }
                ToolbarItem {
                    Button {
                        Task { await model.pollOnce(profileID: profile.id) }
                    } label: {
                        Label("지금 확인", systemImage: "arrow.clockwise")
                    }
                }
            }
        } else {
            ContentUnavailableView(
                "클러스터 없음",
                systemImage: "server.rack",
                description: Text("왼쪽 아래 버튼으로 클러스터를 추가하세요.")
            )
        }
    }

    /// GitHub Desktop-style summary strip: segments split by thin dividers.
    private func statusBar(_ profile: ClusterProfile) -> some View {
        let firing = model.visibleFiringAlerts.count { $0.profileID == profile.id }
        let attention = model.attentionCount(profileID: profile.id)
        let hasError = model.connectionErrors[profile.id] != nil

        return HStack(spacing: 0) {
            statusSegment("상태") {
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor(profile, firing: firing, attention: attention, hasError: hasError))
                        .frame(width: 7, height: 7)
                    Text(statusText(profile, firing: firing, attention: attention, hasError: hasError))
                        .fontWeight(.medium)
                }
            }
            segmentDivider
            statusSegment("Rules") {
                Text("\(profile.rules.count(where: \.isEnabled))/\(profile.rules.count)")
                    .monospacedDigit()
                    .fontWeight(.medium)
            }
            segmentDivider
            statusSegment("발화") {
                Text("\(firing)")
                    .monospacedDigit()
                    .fontWeight(.medium)
                    .foregroundStyle(attention > 0 ? .red : .primary)
            }
            segmentDivider
            statusSegment("마지막 확인") {
                if let last = model.lastPollDate {
                    (Text(last, style: .relative) + Text(" 전"))
                        .monospacedDigit()
                } else {
                    Text("대기 중")
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.bar)
    }

    private func statusSegment(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
            value()
                .font(.callout)
        }
        .frame(minWidth: 64, alignment: .leading)
    }

    private var segmentDivider: some View {
        Divider()
            .frame(height: 26)
            .padding(.horizontal, 14)
    }

    private func statusColor(_ profile: ClusterProfile, firing: Int, attention: Int, hasError: Bool) -> Color {
        if !profile.isEnabled { return .gray }
        if hasError { return .orange }
        if attention > 0 { return .red }
        return firing > 0 ? .yellow : .green
    }

    private func statusText(_ profile: ClusterProfile, firing: Int, attention: Int, hasError: Bool) -> String {
        if !profile.isEnabled { return "감시 꺼짐" }
        if hasError { return "연결 오류" }
        if attention > 0 { return "발화 중" }
        return firing > 0 ? "확인됨" : "정상"
    }

    private func banner(_ message: String, color: Color) -> some View {
        Text(message)
            .font(.callout)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .padding(6)
            .background(color.opacity(0.1))
    }

    // MARK: - Rules pane (Linear-style dense rows)

    private func rulesPane(_ profile: ClusterProfile) -> some View {
        VStack(spacing: 0) {
            paneHeader("Rules", count: profile.rules.count)
            Divider()

            if profile.rules.isEmpty {
                ContentUnavailableView {
                    Label("Rule 없음", systemImage: "list.bullet")
                } description: {
                    Text("툴바의 + 버튼으로 첫 rule을 추가하세요.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(profile.rules) { rule in
                    RuleRow(
                        rule: rule,
                        isFiring: model.firingAlerts.contains { $0.ruleID == rule.id },
                        samples: model.latestSamples[rule.id],
                        error: model.ruleErrors[rule.id]
                    )
                    .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
                    .contentShape(Rectangle())
                    .onTapGesture { editingRule = rule }
                    .contextMenu {
                        Button("편집") { editingRule = rule }
                        Button(rule.isEnabled ? "끄기" : "켜기") {
                            var toggled = rule
                            toggled.isEnabled.toggle()
                            model.upsert(toggled, in: profile.id)
                        }
                        Divider()
                        Button("삭제", role: .destructive) { model.deleteRule(rule, in: profile.id) }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    // MARK: - Events pane (live firing alerts on top, history below)

    private func eventsPane(_ profile: ClusterProfile) -> some View {
        let firing = model.visibleFiringAlerts
            .filter { $0.profileID == profile.id }
            .sorted { $0.since > $1.since }
        let events = model.recentEvents.filter { $0.profileID == profile.id }
        return VStack(spacing: 0) {
            if !firing.isEmpty {
                paneHeader("발화 중", count: firing.count)
                Divider()
                VStack(spacing: 0) {
                    ForEach(firing) { alert in
                        firingRow(alert)
                    }
                }
                .padding(.bottom, 6)
                Divider()
                    .padding(.bottom, 10)
            }

            let silenced = model.activeSilences(for: profile.id)
            if !silenced.isEmpty {
                paneHeader("무시됨", count: silenced.count)
                Divider()
                VStack(spacing: 0) {
                    ForEach(silenced) { silence in
                        silenceRow(silence, profile: profile)
                    }
                }
                .padding(.bottom, 6)
                Divider()
                    .padding(.bottom, 10)
            }

            paneHeader("최근 이벤트", count: events.count)
                .overlay(alignment: .trailing) {
                    if !events.isEmpty {
                        Button {
                            model.clearEvents(profileID: profile.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.tertiary)
                        .help("이벤트 지우기")
                        .padding(.trailing, 14)
                    }
                }
            Divider()

            if events.isEmpty {
                Spacer()
                Text("이벤트 없음")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                List(events) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: entry.event.kind == .fired ? "flame.fill" : "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(entry.event.kind == .fired ? .red : .green)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.event.ruleName)
                                .font(.callout)
                                .lineLimit(1)
                            Text(AlertPresentation.subject(labels: entry.event.labels, value: entry.event.value))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            (Text(entry.event.at, style: .relative) + Text(" 전"))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
                    .help(AlertPresentation.detail(labels: entry.event.labels, value: entry.event.value))
                }
                .listStyle(.plain)
            }
        }
    }

    private func firingRow(_ alert: FiringAlert) -> some View {
        let acked = model.isAcked(alert)
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: acked ? "checkmark.circle.fill" : "flame.fill")
                .font(.caption)
                .foregroundStyle(acked ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(alert.ruleName)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(acked ? .secondary : .primary)
                    .lineLimit(1)
                Text(AlertPresentation.subject(labels: alert.labels, value: alert.value))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Button {
                model.toggleAck(alert)
            } label: {
                Image(systemName: acked ? "arrow.uturn.backward.circle" : "checkmark.circle")
            }
            .buttonStyle(.borderless)
            .help(acked ? "확인 해제" : "확인 — 뱃지에서 제외")
            Menu {
                SilenceMenuItems(model: model, alert: alert)
            } label: {
                Image(systemName: "bell.slash")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("무시 — 알림과 목록에서 제외")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .help(AlertPresentation.detail(labels: alert.labels, value: alert.value))
        .contextMenu { AlertTriageMenu(model: model, alert: alert) }
    }

    private func silenceRow(_ silence: Silence, profile: ClusterProfile) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "bell.slash.fill")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(profile.rules.first { $0.id == silence.ruleID }?.name ?? "삭제된 rule")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(AlertPresentation.subject(labels: silence.labels))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                Text(expiryText(silence))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Menu {
                Button("1시간") { model.updateSilence(silence.id, duration: .oneHour) }
                Button("24시간") { model.updateSilence(silence.id, duration: .oneDay) }
                Button("해소될 때까지") { model.updateSilence(silence.id, duration: .untilResolved) }
                Button("영구") { model.updateSilence(silence.id, duration: .forever) }
                Divider()
                Button("해제") { model.removeSilence(silence.id) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("기간 변경 / 해제")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    private func expiryText(_ silence: Silence) -> String {
        if silence.untilResolved { return "해소될 때까지" }
        if let until = silence.until {
            return until.formatted(date: .abbreviated, time: .shortened) + "까지"
        }
        return "영구"
    }

    /// Raycast-style pane header: quiet label + count capsule.
    private func paneHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("\(count)")
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(.quaternary, in: Capsule())
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

// MARK: - Sidebar row

private struct ProfileRow: View {
    let profile: ClusterProfile
    let firingCount: Int
    let connectionError: String?

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(profile.name)
                    .fontWeight(.medium)
                    .foregroundStyle(profile.isEnabled ? .primary : .secondary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if firingCount > 0 {
                Text("\(firingCount)")
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(.red, in: Capsule())
                    .foregroundStyle(.white)
            }
        }
        .padding(.vertical, 2)
        .help(connectionError ?? "")
    }

    private var subtitle: String {
        switch profile.connectionMode {
        case .direct:
            URL(string: profile.prometheusURLString)?.host() ?? profile.prometheusURLString
        case .kubeProxy:
            profile.kubeContext.isEmpty ? "현재 컨텍스트" : profile.kubeContext
        }
    }

    private var dotColor: Color {
        if !profile.isEnabled { return .gray }
        if connectionError != nil { return .orange }
        return firingCount > 0 ? .red : .green
    }
}

// MARK: - Rule row

private struct RuleRow: View {
    let rule: AlertRule
    let isFiring: Bool
    let samples: [Sample]?
    let error: String?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
                .padding(.top, 5)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(rule.name)
                        .fontWeight(.medium)
                        .foregroundStyle(rule.isEnabled ? .primary : .secondary)
                        .lineLimit(1)
                    if isFiring {
                        chip("FIRING", tint: .red)
                    } else if !rule.isEnabled {
                        chip("OFF", tint: .gray)
                    }
                    Spacer()
                    Text("\(rule.comparison.rawValue) \(rule.threshold.formatted())")
                        .font(.caption)
                        .monospaced()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                }
                Text(rule.query)
                    .font(.caption)
                    .monospaced()
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.tertiary)
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                } else if let samples, !samples.isEmpty {
                    Text(sampleSummary(samples))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 7)
    }

    private func chip(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
    }

    private var dotColor: Color {
        if !rule.isEnabled { return .gray }
        if error != nil { return .orange }
        return isFiring ? .red : .green
    }

    private func sampleSummary(_ samples: [Sample]) -> String {
        let shown = samples.prefix(3).map { sample in
            let name = sample.labels
                .filter { $0.key != "__name__" }
                .sorted { $0.key < $1.key }
                .map(\.value)
                .joined(separator: "/")
            let value = sample.value.formatted(.number.precision(.fractionLength(0...2)))
            return name.isEmpty ? value : "\(name): \(value)"
        }
        let suffix = samples.count > 3 ? " 외 \(samples.count - 3)개" : ""
        return shown.joined(separator: ", ") + suffix
    }
}
