import Combine
import Foundation
import OhMyLimitCore
@preconcurrency import UserNotifications

@MainActor
final class UsageAlertNotifier {
    nonisolated static let thresholdKey = "usageAlertThreshold"
    nonisolated static let defaultThreshold = 80

    private var tracker = UsageAlertTracker()
    private var subscription: AnyCancellable?

    init(monitor: UsageMonitor) {
        subscription = monitor.$accounts.sink { [weak self] accounts in
            self?.observe(accounts)
        }
    }

    static func notificationsDenied() async -> Bool {
        guard let center = Self.center else { return false }
        return await center.notificationSettings().authorizationStatus == .denied
    }

    // UNUserNotificationCenter aborts in a process without a bundle, such as `swift run`.
    private static var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    private func observe(_ accounts: [AccountState]) {
        let threshold = UserDefaults.standard.object(forKey: Self.thresholdKey) as? Int ?? Self.defaultThreshold
        // Track even while alerts are off, so turning them on compares against current values.
        let alerts = tracker.observe(accounts, threshold: Double(threshold))
        guard threshold > 0, !alerts.isEmpty, let center = Self.center else { return }
        let now = Date()
        let requests = alerts.map { Self.request(for: $0, at: now) }
        Task {
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            for request in requests { try? await center.add(request) }
        }
    }

    private static func request(for alert: UsageAlert, at now: Date) -> UNNotificationRequest {
        let window = alert.window
        var details = [alert.accountName, window.label]
        if let duration = window.windowDurationMins.map(CodexQuotaWindow.durationLabel(minutes:)),
           duration != window.label {
            details.append(duration)
        }
        if let resetsAt = window.resetsAt, resetsAt > now {
            details.append(MenuBarPresentation.resetCountdown(until: resetsAt, from: now) + " 후 초기화")
        }
        let content = UNMutableNotificationContent()
        content.title = "\(alert.provider.displayName) 사용량 \(String(format: "%.0f", window.usedPercent))%"
        content.body = details.joined(separator: " · ")
        content.sound = .default
        // One identifier per window, so a newer alert replaces the older one in Notification Center.
        return UNNotificationRequest(identifier: "\(alert.accountID.uuidString).\(window.id)",
                                     content: content, trigger: nil)
    }
}
