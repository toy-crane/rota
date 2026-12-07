import AppKit
import RotaCore
import UserNotifications

/// Sends rota's notices as macOS notifications (docs/decisions/status-notices.md): no buttons, and a click opens
/// the place the notice names. Permission is asked the first time a notice goes out; when it is denied nothing shows
/// and `rota status` still tells.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    /// Opens the panel or the settings window's Accounts tab.
    var open: (NoticeTarget) -> Void = { _ in }
    nonisolated private static let targetKey = "opens"

    /// Notifications need the app bundle; a bare executable (`swift run`, the snapshot tool) sends none.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil
    }

    func start() { center?.delegate = self }

    func post(_ notice: Notice) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = notice.title
        if let body = notice.body { content.body = body }
        content.userInfo = [Self.targetKey: notice.opens.rawValue]
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        Task {
            guard (try? await center.requestAuthorization(options: [.alert])) == true else { return }
            try? await center.add(request)
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let target = (response.notification.request.content.userInfo[Self.targetKey] as? String).flatMap(NoticeTarget.init)
        completionHandler()
        guard let target else { return }
        Task { @MainActor in self.open(target) }
    }

    /// Clicks rota's menu bar item, as a person would, to open the panel. The click toggles, so an open panel is left alone.
    static func openPanel() {
        guard !NSApp.windows.contains(where: { $0.isVisible && $0.className.contains("MenuBarExtra") }) else { return }
        for window in NSApp.windows where window.className.contains("NSStatusBarWindow") {
            if let button = window.contentView.flatMap(statusButton) {
                button.performClick(nil)
                return
            }
        }
    }

    private static func statusButton(in view: NSView) -> NSStatusBarButton? {
        if let button = view as? NSStatusBarButton { return button }
        for subview in view.subviews { if let button = statusButton(in: subview) { return button } }
        return nil
    }
}
