import SwiftUI

/// Cleans up the kubectl proxy child process on any quit path (Cmd+Q included);
/// otherwise the proxy would outlive the app and hold its port.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var onTerminate: (() -> Void)?

    func applicationWillTerminate(_ notification: Notification) {
        Self.onTerminate?()
    }
}

@main
struct AlertsDashboardApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        AppDelegate.onTerminate = { model.shutdown() }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(model: model)
        } label: {
            Image(systemName: model.attentionCount == 0 ? "bell" : "bell.badge.fill")
                .symbolRenderingMode(model.attentionCount == 0 ? .monochrome : .multicolor)
        }
        .menuBarExtraStyle(.window)

        Window("Alerts Dashboard", id: "dashboard") {
            DashboardView(model: model)
                .frame(minWidth: 860, minHeight: 560)
                .onAppear { NSApp.activate(ignoringOtherApps: true) }
        }
        .defaultSize(width: 980, height: 620)

        Settings {
            SettingsView(model: model)
        }
    }
}
