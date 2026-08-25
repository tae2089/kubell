import SwiftUI

/// Silence duration choices for one firing alert, shared by menus.
struct SilenceMenuItems: View {
    let model: AppModel
    let alert: FiringAlert

    var body: some View {
        Button("1시간 무시") { model.silence(alert, duration: .oneHour) }
        Button("24시간 무시") { model.silence(alert, duration: .oneDay) }
        Button("해소될 때까지 무시") { model.silence(alert, duration: .untilResolved) }
        Divider()
        Button("영구 무시") { model.silence(alert, duration: .forever) }
    }
}

/// Full triage context menu: acknowledge toggle plus silence options.
struct AlertTriageMenu: View {
    let model: AppModel
    let alert: FiringAlert

    var body: some View {
        Button(model.isAcked(alert) ? "확인 해제" : "확인") { model.toggleAck(alert) }
        Divider()
        SilenceMenuItems(model: model, alert: alert)
    }
}
