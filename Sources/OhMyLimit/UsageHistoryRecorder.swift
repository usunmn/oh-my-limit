import Combine
import Foundation
import OhMyLimitCore

/// Records every published account list into `usage-history.json` beside the account list.
@MainActor
final class UsageHistoryRecorder: ObservableObject {
    @Published private(set) var history: UsageHistory
    private let file: URL
    private var subscription: AnyCancellable?

    init(monitor: UsageMonitor) {
        let file = monitor.store.directory.appendingPathComponent("usage-history.json")
        self.file = file
        history = UsageHistory.load(from: file)
        // An unreadable account list publishes no accounts; recording it would erase every series.
        subscription = monitor.$accounts.sink { [weak self, weak monitor] accounts in
            guard monitor?.configurationReadable == true else { return }
            self?.record(accounts)
        }
    }

    private func record(_ accounts: [AccountState]) {
        var next = history
        next.record(accounts, at: Date())
        guard next != history else { return }
        history = next
        // The chart keeps the in-memory copy; a failed write is retried on the next change.
        try? history.save(to: file)
    }
}
