import Foundation
import Testing
@testable import OhMyLimitCore

struct UsageHistoryTests {
    private static let accountID = UUID()
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private static func window(_ id: String = "codex.primary", used: Double, known: Bool = true) -> CodexQuotaWindow {
        CodexQuotaWindow(id: id, label: "5시간", usedPercent: used, windowDurationMins: 300,
                         resetsAt: nil, usageKnown: known)
    }

    private static func state(_ id: UUID = UsageHistoryTests.accountID, minutes: Double, _ windows: [CodexQuotaWindow],
                              visible: [String]? = nil) -> AccountState {
        let profile = AccountProfile(id: id, name: "개인", homePath: "/tmp/history", isManaged: false,
                                     authentication: .oauth, visibleWindowIDs: visible)
        return AccountState(profile: profile, snapshot: CodexUsageSnapshot(
            identity: CodexIdentity(email: "personal@example.com"), windows: windows,
            fetchedAt: start.addingTimeInterval(minutes * 60)
        ))
    }

    /// Records one window at each (minute, percent) in turn and returns the kept samples as the same pairs.
    private static func recorded(_ observations: [(minutes: Double, used: Double)]) -> [[Double]] {
        var history = UsageHistory()
        for observation in observations {
            history.record([state(minutes: observation.minutes, [window(used: observation.used)])],
                           at: start.addingTimeInterval(observation.minutes * 60))
        }
        return history.samples(accountID: accountID, windowID: "codex.primary").map {
            [$0.date.timeIntervalSince(start) / 60, $0.usedPercent]
        }
    }

    @Test func unchangedValueIsSampledAtMostEveryTenMinutes() {
        #expect(Self.recorded([(0, 34), (5, 34), (9, 34), (10, 34), (11, 34)]) == [[0, 34], [10, 34]])
    }

    @Test func changedValueIsSampledRightAway() {
        #expect(Self.recorded([(0, 34), (1, 35), (2, 34)]) == [[0, 34], [1, 35], [2, 34]])
    }

    @Test func snapshotFetchedBeforeTheLastSampleAddsNothing() {
        var history = UsageHistory()
        let cached = Self.state(minutes: 0, [Self.window(used: 34)])
        history.record([cached], at: Self.start)
        // The same cached snapshot an hour later, then an older one with a new value.
        history.record([cached], at: Self.start.addingTimeInterval(3_600))
        history.record([Self.state(minutes: -5, [Self.window(used: 90)])], at: Self.start.addingTimeInterval(3_600))
        #expect(history.samples(accountID: Self.accountID, windowID: "codex.primary")
                == [UsageSample(date: Self.start, usedPercent: 34)])
    }

    @Test func samplesOlderThanSevenDaysAreDropped() {
        let week = 7 * 24 * 60.0
        #expect(Self.recorded([(0, 10), (60, 20), (week + 30, 30)]) == [[60, 20], [week + 30, 30]])
    }

    @Test func removedAccountsAreDroppedButAccountsWithoutSnapshotsKeepTheirSamples() {
        let other = UUID()
        var history = UsageHistory()
        history.record([Self.state(minutes: 0, [Self.window(used: 10)]),
                        Self.state(other, minutes: 0, [Self.window(used: 20)])], at: Self.start)
        var waiting = Self.state(minutes: 1, [])
        waiting.snapshot = nil
        history.record([waiting], at: Self.start.addingTimeInterval(60))
        #expect(history.samples(accountID: Self.accountID, windowID: "codex.primary").map(\.usedPercent) == [10])
        #expect(history.samples(accountID: other, windowID: "codex.primary").isEmpty)
    }

    @Test func unknownAndHiddenWindowsAreIgnored() {
        var history = UsageHistory()
        let windows = [Self.window("shown", used: 40), Self.window("hidden", used: 50),
                       Self.window("unknown", used: 0, known: false)]
        history.record([Self.state(minutes: 0, windows, visible: ["shown", "unknown"])], at: Self.start)
        #expect(history.samples(accountID: Self.accountID, windowID: "shown").map(\.usedPercent) == [40])
        #expect(history.samples(accountID: Self.accountID, windowID: "hidden").isEmpty)
        #expect(history.samples(accountID: Self.accountID, windowID: "unknown").isEmpty)
    }

    @Test func savedHistoryRoundTripsWithOwnerOnlyPermissionsAndNoIdentity() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("History-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("usage-history.json")
        var history = UsageHistory()
        history.record([Self.state(minutes: 0, [Self.window(used: 34), Self.window("codex.secondary", used: 62)])],
                       at: Self.start)
        history.record([Self.state(minutes: 1, [Self.window(used: 35), Self.window("codex.secondary", used: 62)])],
                       at: Self.start.addingTimeInterval(60))

        try history.save(to: file)

        #expect(UsageHistory.load(from: file) == history)
        #expect(UsageHistory.load(from: file).samples(accountID: Self.accountID, windowID: "codex.primary").count == 2)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(!text.contains("personal@example.com"))
        #expect(!text.contains("개인"))
    }

    @Test func missingOrCorruptFileStartsEmpty() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("History-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("usage-history.json")
        #expect(UsageHistory.load(from: file) == UsageHistory())
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("{\"series\":[1,2".utf8).write(to: file)
        #expect(UsageHistory.load(from: file) == UsageHistory())
    }
}
