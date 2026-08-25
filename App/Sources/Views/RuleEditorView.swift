import AlertsCore
import SwiftUI

struct RuleEditorView: View {
    @Environment(\.dismiss) private var dismiss

    private let existingID: UUID?
    private let onSave: (AlertRule) -> Void

    @State private var name: String
    @State private var query: String
    @State private var comparison: Comparison
    @State private var threshold: Double?
    @State private var forMinutes: Double
    @State private var isEnabled: Bool

    @FocusState private var focusedField: Field?

    private enum Field {
        case name, query
    }

    init(rule: AlertRule?, onSave: @escaping (AlertRule) -> Void) {
        self.existingID = rule?.id
        self.onSave = onSave
        _name = State(initialValue: rule?.name ?? "")
        _query = State(initialValue: rule?.query ?? "")
        _comparison = State(initialValue: rule?.comparison ?? .greaterThan)
        _threshold = State(initialValue: rule?.threshold)
        _forMinutes = State(initialValue: (rule?.forDuration ?? 0) / 60)
        _isEnabled = State(initialValue: rule?.isEnabled ?? true)
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Form {
                Section("이름") {
                    // HStack keeps the grouped form from treating this as a
                    // label/value row (which right-aligns the text).
                    HStack {
                        TextField("", text: $name, prompt: Text("High CPU"))
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.leading)
                            .focused($focusedField, equals: .name)
                    }
                }

                Section {
                    TextEditor(text: $query)
                        .font(.body.monospaced())
                        .frame(minHeight: 64)
                        .focused($focusedField, equals: .query)
                        .overlay(alignment: .topLeading) {
                            if query.isEmpty {
                                Text("sum(rate(container_cpu_usage_seconds_total[5m])) by (pod)")
                                    .font(.body.monospaced())
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 8)
                                    .padding(.leading, 5)
                                    .allowsHitTesting(false)
                            }
                        }
                } header: {
                    Text("PromQL 쿼리")
                } footer: {
                    Text("쿼리 결과의 각 시리즈가 아래 조건을 만족하면 alert 발화.")
                }

                Section("발화 조건") {
                    LabeledContent("조건") {
                        HStack(spacing: 8) {
                            Picker("", selection: $comparison) {
                                ForEach(Comparison.allCases, id: \.self) { comparison in
                                    Text(comparison.rawValue).tag(comparison)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 70)

                            TextField("", value: $threshold, format: .number, prompt: Text("80"))
                                .multilineTextAlignment(.trailing)
                                .frame(width: 100)
                        }
                    }

                    LabeledContent("지속 시간") {
                        HStack(spacing: 8) {
                            Text(forMinutes == 0 ? "즉시" : "\(Int(forMinutes))분")
                                .monospacedDigit()
                            Stepper("", value: $forMinutes, in: 0...120, step: 1)
                                .labelsHidden()
                        }
                    }
                }

                Section {
                    Toggle("활성화", isOn: $isEnabled)
                } footer: {
                    if forMinutes > 0 {
                        Text("조건이 \(Int(forMinutes))분 동안 계속 유지될 때만 알림. 잠깐 튀는 값은 무시됨.")
                    } else {
                        Text("조건을 만족하는 즉시 알림.")
                    }
                }
            }
            .formStyle(.grouped)

            footerBar
        }
        .frame(width: 520, height: 540)
        .onAppear { focusedField = name.isEmpty ? .name : .query }
    }

    private var header: some View {
        HStack {
            Image(systemName: existingID == nil ? "plus.circle.fill" : "pencil.circle.fill")
                .font(.title2)
                .foregroundStyle(.tint)
            Text(existingID == nil ? "새 Alert Rule" : "Rule 편집")
                .font(.title3.weight(.semibold))
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var footerBar: some View {
        HStack {
            if !isValid {
                Text(validationHint)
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
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && threshold != nil
    }

    private var validationHint: String {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "이름을 입력하세요" }
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "PromQL 쿼리를 입력하세요" }
        return "임계값을 입력하세요"
    }

    private func save() {
        guard let threshold else { return }
        onSave(
            AlertRule(
                id: existingID ?? UUID(),
                name: name.trimmingCharacters(in: .whitespaces),
                query: query.trimmingCharacters(in: .whitespacesAndNewlines),
                comparison: comparison,
                threshold: threshold,
                forDuration: forMinutes * 60,
                isEnabled: isEnabled
            )
        )
        dismiss()
    }
}
