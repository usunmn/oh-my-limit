import Foundation

public struct UsageAlert: Equatable, Sendable {
    public let accountID: UUID
    public let accountName: String
    public let provider: AccountProvider
    public let window: CodexQuotaWindow
}

/// Alerts when a visible, known quota window moves from below the threshold to at or above it.
/// Edge-triggered rather than keyed on `resetsAt`, because some providers move `resetsAt` by
/// seconds between fetches. A reset drops the percentage below the threshold, which re-arms it.
public struct UsageAlertTracker: Sendable {
    private struct Key: Hashable, Sendable {
        let accountID: UUID
        let windowID: String
    }

    private var lastPercents: [Key: Double] = [:]

    public init() {}

    /// The first observation of a window only records it, so snapshots cached before launch never alert.
    public mutating func observe(_ accounts: [AccountState], threshold: Double) -> [UsageAlert] {
        var percents: [Key: Double] = [:]
        var alerts: [UsageAlert] = []
        for account in accounts {
            for window in account.visibleWindows where window.usageKnown {
                let key = Key(accountID: account.id, windowID: window.id)
                percents[key] = window.usedPercent
                if let previous = lastPercents[key], previous < threshold, window.usedPercent >= threshold {
                    alerts.append(UsageAlert(accountID: account.id, accountName: account.profile.name,
                                             provider: account.profile.provider, window: window))
                }
            }
        }
        lastPercents = percents
        return alerts
    }
}
