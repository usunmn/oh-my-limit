import Foundation

public struct UsageSample: Codable, Equatable, Sendable {
    public let date: Date
    public let usedPercent: Double

    public init(date: Date, usedPercent: Double) {
        self.date = date
        self.usedPercent = usedPercent
    }
}

/// The last seven days of used percentages per account quota window. It stores only account
/// UUIDs, window ids, dates and percentages: no names, emails or tokens.
public struct UsageHistory: Codable, Equatable, Sendable {
    public static let retention: TimeInterval = 7 * 86_400
    /// An unchanged percentage is sampled at most this often, which keeps the file small.
    static let unchangedInterval: TimeInterval = 600

    private struct Key: Codable, Hashable, Sendable {
        let accountID: UUID
        let windowID: String
    }

    private var series: [Key: [UsageSample]] = [:]

    public init() {}

    /// Samples for one window, oldest first.
    public func samples(accountID: UUID, windowID: String) -> [UsageSample] {
        series[Key(accountID: accountID, windowID: windowID)] ?? []
    }

    /// Samples every visible window with a known percentage, using the same rules as
    /// `UsageAlertTracker`. A sample is dated by its snapshot's fetch time, so a cached or stale
    /// snapshot never adds a newer point. Drops removed accounts and samples older than `retention`.
    public mutating func record(_ accounts: [AccountState], at now: Date) {
        let present = Set(accounts.map(\.id))
        series = series.filter { present.contains($0.key.accountID) }
        for account in accounts {
            guard let date = account.snapshot?.fetchedAt else { continue }
            for window in account.visibleWindows where window.usageKnown {
                let key = Key(accountID: account.id, windowID: window.id)
                if let last = series[key]?.last {
                    let elapsed = date.timeIntervalSince(last.date)
                    if elapsed <= 0 || (elapsed < Self.unchangedInterval && last.usedPercent == window.usedPercent) {
                        continue
                    }
                }
                series[key, default: []].append(UsageSample(date: date, usedPercent: window.usedPercent))
            }
        }
        let cutoff = now.addingTimeInterval(-Self.retention)
        series = series.compactMapValues { samples in
            let kept = samples.filter { $0.date >= cutoff }
            return kept.isEmpty ? nil : kept
        }
    }

    /// A missing or unreadable file starts an empty history.
    public static func load(from file: URL) -> UsageHistory {
        (try? JSONDecoder().decode(UsageHistory.self, from: Data(contentsOf: file))) ?? UsageHistory()
    }

    /// Replaces the file atomically, readable only by the owner.
    public func save(to file: URL) throws {
        try AccountStore.preparePrivateDirectory(file.deletingLastPathComponent())
        try AccountStore.writePrivate(JSONEncoder().encode(self), to: file)
    }
}
