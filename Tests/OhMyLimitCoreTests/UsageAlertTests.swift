import Foundation
import Testing
@testable import OhMyLimitCore

struct UsageAlertTests {
    private static let accountID = UUID()

    private static func window(_ id: String = "claude.weekly", used: Double, known: Bool = true) -> CodexQuotaWindow {
        CodexQuotaWindow(id: id, label: "주간", usedPercent: used, windowDurationMins: 10_080,
                         resetsAt: nil, usageKnown: known)
    }

    private static func state(_ windows: [CodexQuotaWindow]?, visible: [String]? = nil) -> AccountState {
        let profile = AccountProfile(id: accountID, name: "개인", homePath: "/tmp/alerts", isManaged: true,
                                     provider: .claude, authentication: .oauth, visibleWindowIDs: visible)
        return AccountState(profile: profile,
                            snapshot: windows.map { CodexUsageSnapshot(identity: CodexIdentity(), windows: $0) })
    }

    /// Observes one window at each percentage in turn, at an 80% threshold.
    private static func alertCounts(_ percents: [Double]) -> [Int] {
        var tracker = UsageAlertTracker()
        return percents.map { tracker.observe([state([window(used: $0)])], threshold: 80).count }
    }

    @Test func firstObservationDoesNotAlert() {
        #expect(Self.alertCounts([95]) == [0])
    }

    @Test func crossingAlertsWithTheCrossingWindow() {
        var tracker = UsageAlertTracker()
        #expect(tracker.observe([Self.state([Self.window(used: 79)])], threshold: 80).isEmpty)
        let crossed = Self.window(used: 80)
        #expect(tracker.observe([Self.state([crossed])], threshold: 80)
                == [UsageAlert(accountID: Self.accountID, accountName: "개인", provider: .claude, window: crossed)])
    }

    @Test func stayingAboveDoesNotRepeat() {
        #expect(Self.alertCounts([70, 85, 90, 100, 85]) == [0, 1, 0, 0, 0])
    }

    @Test func droppingBelowAndCrossingAgainAlertsAgain() {
        #expect(Self.alertCounts([70, 85, 5, 92]) == [0, 1, 0, 1])
    }

    @Test func unknownAndHiddenWindowsNeverAlert() {
        var tracker = UsageAlertTracker()
        func alertedWindows(at used: Double) -> [String] {
            let windows = [
                Self.window("shown", used: used),
                Self.window("hidden", used: used),
                Self.window("unknown", used: used, known: false),
            ]
            return tracker.observe([Self.state(windows, visible: ["shown", "unknown"])], threshold: 80)
                .map(\.window.id)
        }
        #expect(alertedWindows(at: 10) == [])
        #expect(alertedWindows(at: 95) == ["shown"])
    }

    @Test func returningAccountDoesNotAlertOnItsFirstObservation() {
        // Removed from the list, or still listed but with no snapshot.
        for gap: [AccountState] in [[], [Self.state(nil)]] {
            var tracker = UsageAlertTracker()
            #expect(tracker.observe([Self.state([Self.window(used: 50)])], threshold: 80).isEmpty)
            #expect(tracker.observe(gap, threshold: 80).isEmpty)
            #expect(tracker.observe([Self.state([Self.window(used: 95)])], threshold: 80).isEmpty)
        }
    }
}
