import enum CodexBarCore.ProviderInteractionContext
import Combine
import Foundation
import Testing
@testable import OhMyLimitCore

@MainActor
struct UsageMonitorTests {
    private let now = Date(timeIntervalSince1970: 1_789_400_000)

    nonisolated private func snapshot(percent: Double = 34, identity: CodexIdentity = CodexIdentity(
        email: "test@example.com", planType: "plus"
    )) -> CodexUsageSnapshot {
        CodexUsageSnapshot(
            identity: identity,
            windows: [CodexQuotaWindow(
                id: "codex.primary", label: "주간", usedPercent: percent,
                windowDurationMins: 10_080, resetsAt: now.addingTimeInterval(3600)
            )], fetchedAt: now, source: .codexBar
        )
    }

    @Test(arguments: [AccountProvider.codex, .claude, .antigravity, .opencode])
    func onlyActiveConnectionsFetch(_ provider: AccountProvider) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AccountStore(directory: root)
        let old = AccountProfile(name: "Old", homePath: root.path, isManaged: false,
                                 provider: provider, authentication: .oauth)
        try store.save([old])
        let clock = MonitorClock(now)
        let data = snapshot()
        let monitor = UsageMonitor(store: store, fetch: { requested in
            #expect(requested == provider)
            return data
        }, clock: { clock.now })
        #expect(monitor.refresh(old.id) == nil)
        let id = try #require(monitor.connect(provider))
        #expect(monitor.connect(provider) == id)
        let tasks = monitor.refreshAll()
        #expect(tasks.count == 1)
        for task in tasks { await task.value }
        #expect(monitor.activeAccounts.map(\.id) == [id])
        #expect(monitor.accounts.first?.snapshot == nil)
        #expect(monitor.accounts.last?.snapshot == data)
        clock.advance(by: provider == .codex ? 44 : 299)
        #expect(monitor.refresh(id, manual: false) == nil)
        clock.advance(by: 1)
        await (try #require(monitor.refresh(id, manual: false))).value
    }

    @Test(arguments: [(100.0, 3.0), (42.0, 99.0)])
    func codexSummaryUsesMainWeeklyQuotaInsteadOfReserve(_ percentages: (Double, Double)) throws {
        let state = AccountState(
            profile: AccountProfile(name: "Codex", homePath: "/fixture", isManaged: false, authentication: .oauth),
            snapshot: CodexUsageSnapshot(identity: CodexIdentity(), windows: [
                CodexQuotaWindow(id: "base_model_inference.primary", label: "gpt-reserve",
                    usedPercent: percentages.1, windowDurationMins: 10_080, resetsAt: nil),
                CodexQuotaWindow(id: "codex.primary", label: "주간",
                    usedPercent: percentages.0, windowDurationMins: 10_080, resetsAt: nil),
                CodexQuotaWindow(id: "codex_bengalfox.secondary", label: "Spark",
                    usedPercent: 0, windowDurationMins: 10_080, resetsAt: nil)
            ], fetchedAt: now)
        )

        #expect(state.menuWindow?.id == "codex.primary")
        #expect(state.menuWindow?.usedPercent == percentages.0)
    }

    @Test func codexSummaryPrefersMainShortWindowOverReserveWeekly() throws {
        let state = AccountState(
            profile: AccountProfile(name: "Codex", homePath: "/fixture", isManaged: false, authentication: .oauth),
            snapshot: CodexUsageSnapshot(identity: CodexIdentity(), windows: [
                CodexQuotaWindow(id: "base_model_inference.primary", label: "gpt-reserve",
                    usedPercent: 3, windowDurationMins: 10_080, resetsAt: nil),
                CodexQuotaWindow(id: "codex.primary", label: "5시간",
                    usedPercent: 55, windowDurationMins: 300, resetsAt: nil)
            ], fetchedAt: now)
        )

        #expect(state.menuWindow?.id == "codex.primary")
        #expect(state.menuWindow?.usedPercent == 55)
    }

    @Test func codexSummaryDoesNotSubstituteReserveWhenMainQuotaIsUnavailable() {
        let state = AccountState(
            profile: AccountProfile(name: "Codex", homePath: "/fixture", isManaged: false, authentication: .oauth),
            snapshot: CodexUsageSnapshot(identity: CodexIdentity(), windows: [
                CodexQuotaWindow(id: "base_model_inference.primary", label: "gpt-reserve",
                    usedPercent: 3, windowDurationMins: 10_080, resetsAt: nil),
                CodexQuotaWindow(id: "codex.primary", label: "주간",
                    usedPercent: 0, windowDurationMins: 10_080, resetsAt: nil, usageKnown: false),
                CodexQuotaWindow(id: "codex_bengalfox.secondary", label: "Spark",
                    usedPercent: 0, windowDurationMins: 10_080, resetsAt: nil)
            ], fetchedAt: now)
        )

        #expect(state.menuWindow == nil)
    }

    @Test func antigravityMenuExcludesUnknownUsageAndSelectsTheMostConsumedWeeklyPool() {
        let profile = AccountProfile(
            name: "Antigravity", homePath: "/local/user", isManaged: false, provider: .antigravity
        )
        let windows = [
            CodexQuotaWindow(id: "unknown", label: "Unknown", usedPercent: 0,
                windowDurationMins: 10_080, resetsAt: nil, usageKnown: false),
            CodexQuotaWindow(id: "gemini-weekly", label: "Gemini", usedPercent: 25,
                windowDurationMins: 10_080, resetsAt: nil),
            CodexQuotaWindow(id: "claude-weekly", label: "Claude + GPT", usedPercent: 82,
                windowDurationMins: 10_080, resetsAt: nil),
            CodexQuotaWindow(id: "gemini-session", label: "Gemini", usedPercent: 99,
                windowDurationMins: 300, resetsAt: nil),
        ]
        let state = AccountState(
            profile: profile,
            snapshot: CodexUsageSnapshot(identity: CodexIdentity(), windows: windows, fetchedAt: now)
        )

        #expect(state.menuWindow?.id == "claude-weekly")
    }

    nonisolated private func antigravityWindows() -> [CodexQuotaWindow] {
        [
            CodexQuotaWindow(id: "gemini-5h", label: "Gemini", usedPercent: 90,
                windowDurationMins: 300, resetsAt: nil),
            CodexQuotaWindow(id: "gemini-weekly", label: "Gemini", usedPercent: 20,
                windowDurationMins: 10_080, resetsAt: nil),
            CodexQuotaWindow(id: "3p-weekly", label: "Claude + GPT", usedPercent: 70,
                windowDurationMins: 10_080, resetsAt: nil),
        ]
    }

    @Test func visibleWindowsKeepServerOrderAndFallBackWhenNoSelectedModelExists() {
        var state = AccountState(
            profile: AccountProfile(name: "Antigravity", homePath: "/local/user", isManaged: false,
                                    provider: .antigravity),
            snapshot: CodexUsageSnapshot(identity: CodexIdentity(), windows: antigravityWindows(), fetchedAt: now)
        )
        #expect(state.visibleWindows.map(\.id) == ["gemini-5h", "gemini-weekly", "3p-weekly"])
        #expect(state.hiddenWindowCount == 0)

        state.profile.visibleWindowIDs = ["3p-weekly", "gemini-5h", "renamed-model"]
        #expect(state.visibleWindows.map(\.id) == ["gemini-5h", "3p-weekly"])
        #expect(state.hiddenWindowCount == 1)

        state.profile.visibleWindowIDs = ["renamed-model"]
        #expect(state.visibleWindows.map(\.id) == ["gemini-5h", "gemini-weekly", "3p-weekly"])
        #expect(state.hiddenWindowCount == 0)
    }

    @Test func antigravityMenuChoosesOnlyAmongSelectedWindows() {
        var state = AccountState(
            profile: AccountProfile(name: "Antigravity", homePath: "/local/user", isManaged: false,
                                    provider: .antigravity),
            snapshot: CodexUsageSnapshot(identity: CodexIdentity(), windows: antigravityWindows(), fetchedAt: now)
        )
        #expect(state.menuWindow?.id == "3p-weekly")

        state.profile.visibleWindowIDs = ["gemini-5h", "gemini-weekly"]
        #expect(state.menuWindow?.id == "gemini-weekly")

        state.profile.visibleWindowIDs = ["gemini-5h"]
        #expect(state.menuWindow?.id == "gemini-5h")
    }

    @Test func codexMenuShowsASelectedWindowWhenMainQuotaIsHidden() {
        var state = AccountState(
            profile: AccountProfile(name: "Codex", homePath: "/fixture", isManaged: false, authentication: .oauth),
            snapshot: CodexUsageSnapshot(identity: CodexIdentity(), windows: [
                CodexQuotaWindow(id: "codex.primary", label: "주간", usedPercent: 40,
                    windowDurationMins: 10_080, resetsAt: nil),
                CodexQuotaWindow(id: "spark.primary", label: "Spark", usedPercent: 12,
                    windowDurationMins: 300, resetsAt: nil),
            ], fetchedAt: now)
        )
        #expect(state.menuWindow?.id == "codex.primary")

        state.profile.visibleWindowIDs = ["spark.primary"]
        #expect(state.menuWindow?.id == "spark.primary")
    }

    @Test func visibleWindowSelectionPersistsAndFullSetMeansShowAll() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Visible-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let data = CodexUsageSnapshot(
            identity: CodexIdentity(email: "local@example.com"), windows: antigravityWindows(),
            fetchedAt: now, source: .antigravityCLI
        )
        let monitor = UsageMonitor(store: AccountStore(directory: root), fetch: { _ in data })
        let id = try #require(monitor.connect(.antigravity))
        await monitor.refresh(id)?.value

        #expect(monitor.setVisibleWindows(id, ["gemini-weekly", "gemini-5h"]))
        #expect(monitor.accounts[0].profile.visibleWindowIDs == ["gemini-5h", "gemini-weekly"])
        #expect(try monitor.store.load()[0].visibleWindowIDs == ["gemini-5h", "gemini-weekly"])

        let restored = UsageMonitor(store: monitor.store)
        #expect(restored.accounts[0].profile.visibleWindowIDs == ["gemini-5h", "gemini-weekly"])
        #expect(restored.accounts[0].visibleWindows.map(\.id) == ["gemini-5h", "gemini-weekly"])
        #expect(restored.accounts[0].menuWindow?.id == "gemini-weekly")

        #expect(monitor.setVisibleWindows(id, Set(data.windows.map(\.id))))
        #expect(monitor.accounts[0].profile.visibleWindowIDs == nil)
        #expect(monitor.setVisibleWindows(id, ["3p-weekly"]))
        #expect(monitor.setVisibleWindows(id, nil))
        #expect(try monitor.store.load()[0].visibleWindowIDs == nil)
    }

    @Test func antigravityRefreshNeedsNoCodexAndRestoresItsOwnCache() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let data = CodexUsageSnapshot(
            identity: CodexIdentity(email: "local@example.com"), windows: snapshot().windows,
            fetchedAt: now, source: .antigravityCLI
        )
        let monitor = UsageMonitor(store: AccountStore(directory: root), fetch: { _ in data })
        let id = try #require(monitor.connect(.antigravity))
        #expect(monitor.connect(.antigravity) == id)

        let request = try #require(monitor.refresh(id))
        await request.value

        #expect(monitor.accounts.count == 1)
        #expect(monitor.accounts[0].snapshot == data)
        #expect(monitor.accounts[0].error == nil)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("profiles").path))
        let restored = UsageMonitor(store: monitor.store)
        #expect(restored.accounts[0].profile.provider == .antigravity)
        #expect(restored.accounts[0].snapshot == data)
    }

    @Test func localAntigravityDisconnectDeletesPrivateCacheAndLoadTightensPermissions() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CachePermissions-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let data = snapshot()
        let monitor = UsageMonitor(store: AccountStore(directory: root), fetch: { _ in data })
        let id = try #require(monitor.connect(.antigravity))
        await (try #require(monitor.refresh(id))).value
        let folder = root.appendingPathComponent("snapshots")
        let file = folder.appendingPathComponent("\(id.uuidString).json")
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        for directory in [root, folder] {
            #expect(try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int == 0o700)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        let restored = UsageMonitor(store: monitor.store)
        #expect(restored.accounts[0].snapshot == data)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        for directory in [root, folder] {
            #expect(try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int == 0o700)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        }
        await (try #require(monitor.refresh(id))).value
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        for directory in [root, folder] {
            #expect(try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int == 0o700)
        }
        monitor.disconnect(id)
        #expect(monitor.accounts.isEmpty)
        #expect(try monitor.store.load().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func identityFreeCLIReportDoesNotInheritTheCachedLocalAccount() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let local = snapshot()
        let first = UsageMonitor(store: AccountStore(directory: root), fetch: { _ in local })
        let id = try #require(first.connect(.antigravity))
        await first.refresh(id)?.value
        let anonymous = CodexUsageSnapshot(
            identity: CodexIdentity(), windows: snapshot(percent: 72).windows,
            fetchedAt: now, source: .antigravityCLI
        )
        let restored = UsageMonitor(store: first.store, fetch: { _ in anonymous })
        #expect(restored.accounts[0].snapshot?.identity.email == "test@example.com")

        await restored.refresh(id)?.value

        #expect(restored.accounts[0].snapshot == anonymous)
        #expect(restored.accounts[0].snapshot?.identity.email == nil)
    }

    @Test func menuClickRecoversBlockedClaudeReadOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let data = snapshot()
        let monitor = UsageMonitor(store: AccountStore(directory: root), fetch: { _ in
            guard ProviderInteractionContext.current == .userInitiated else { throw CodexBarError.claudeBackground }
            return data
        }, clock: { data.fetchedAt })
        let id = try #require(monitor.connect(.claude))
        await (try #require(monitor.refresh(id, manual: false))).value
        #expect(monitor.accounts.first?.error != nil)
        #expect(monitor.refreshAll(manual: false).isEmpty)
        await (try #require(monitor.refreshOnMenuOpen().first)).value
        #expect(monitor.accounts.first?.snapshot == data)
        #expect(monitor.accounts.first?.error == nil)
        #expect(monitor.refreshOnMenuOpen().isEmpty)
    }

    @Test func menuClickHonorsClaudeRetryAfter() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = MonitorClock(now)
        let retry = now.addingTimeInterval(1200)
        let monitor = UsageMonitor(store: AccountStore(directory: root), fetch: { _ in
            throw CodexBarError.claudeRateLimited(retry)
        }, clock: { clock.now })
        let id = try #require(monitor.connect(.claude))
        await (try #require(monitor.refresh(id, manual: false))).value
        clock.advance(by: 1199)
        #expect(monitor.refreshOnMenuOpen().isEmpty)
        clock.advance(by: 1)
        await (try #require(monitor.refresh(id, manual: false))).value
    }

    @Test func claudeCLICacheKeepsOriginalObservationTime() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = MonitorClock(now)
        let data = CodexUsageSnapshot(identity: CodexIdentity(), windows: snapshot().windows,
                                      fetchedAt: now, source: .claudeCLI)
        let monitor = UsageMonitor(store: AccountStore(directory: root), fetch: { _ in data }, clock: { clock.now })
        let id = try #require(monitor.connect(.claude))
        await (try #require(monitor.refresh(id))).value
        clock.advance(by: 899)
        #expect(!monitor.accounts[0].isStale(at: clock.now))
        #expect(monitor.refresh(id, manual: false) == nil)
        clock.advance(by: 1)
        await (try #require(monitor.refresh(id, manual: false))).value
        #expect(monitor.refresh(id, manual: false) == nil)
        let restored = UsageMonitor(store: monitor.store)
        #expect(restored.accounts[0].snapshot == data)
        clock.advance(by: 61)
        #expect(restored.accounts[0].isStale(at: clock.now))
    }

    @Test func claudeResetEndsCacheEarly() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = MonitorClock(now)
        let window = CodexQuotaWindow(id: "claude.session", label: "5시간", usedPercent: 80,
                                      windowDurationMins: 300, resetsAt: now.addingTimeInterval(180))
        let data = CodexUsageSnapshot(identity: CodexIdentity(), windows: [window], fetchedAt: now, source: .claudeCLI)
        let monitor = UsageMonitor(store: AccountStore(directory: root), fetch: { _ in data }, clock: { clock.now })
        let id = try #require(monitor.connect(.claude))
        await (try #require(monitor.refresh(id))).value
        clock.advance(by: 179)
        #expect(monitor.refreshOnMenuOpen().isEmpty)
        clock.advance(by: 1)
        await (try #require(monitor.refresh(id, manual: false))).value
        #expect(monitor.refresh(id, manual: false) == nil)
    }

    @Test func failureKeepsTheLastSuccessfulSnapshotAndBacksOff() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let data = snapshot()
        let responses = MonitorResponses(snapshot: data)
        let clock = now
        let monitor = UsageMonitor(store: AccountStore(directory: root), fetch: { _ in try await responses.next() }, clock: { clock })
        let id = try #require(monitor.connect(.codex))
        let first = try #require(monitor.refresh(id))
        await first.value
        await responses.fail()
        let second = try #require(monitor.refresh(id))
        await second.value

        #expect(monitor.accounts[0].snapshot == data)
        #expect(monitor.accounts[0].error != nil)
        #expect(monitor.accounts[0].isStale(at: now))
        #expect(monitor.refresh(id, manual: false) == nil)
        #expect(!monitor.accounts[0].isRefreshing)
    }

    @Test(arguments: [(1, 60.0), (2, 120.0), (3, 240.0), (4, 480.0),
                      (5, 900.0), (6, 900.0), (7, 900.0)])
    func failureBackoffScheduleReopensAtRetryAndManualRefreshBypassesIt(
        _ row: (Int, TimeInterval)
    ) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Backoff-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = MonitorClock(now)
        let responses = MonitorResponses(snapshot: snapshot())
        await responses.fail()
        let monitor = UsageMonitor(store: AccountStore(directory: root), fetch: { _ in try await responses.next() }, clock: { clock.now })
        let id = try #require(monitor.connect(.codex))
        // Each manual attempt must bypass the still-closed previous retry gate.
        for _ in 0..<row.0 {
            await (try #require(monitor.refresh(id))).value
        }
        clock.advance(by: row.1 - 1)
        #expect(monitor.refresh(id, manual: false) == nil)
        clock.advance(by: 1)
        await (try #require(monitor.refresh(id, manual: false))).value
        await responses.succeed()
        await (try #require(monitor.refresh(id))).value
        #expect(monitor.accounts[0].error == nil)
        // The old snapshot is older than the healthy gate, so only stale backoff
        // could block this automatic request after success.
        await (try #require(monitor.refresh(id, manual: false))).value
        await responses.fail()
        await (try #require(monitor.refresh(id))).value
        clock.advance(by: 59)
        #expect(monitor.refresh(id, manual: false) == nil)
        clock.advance(by: 1)
        await (try #require(monitor.refresh(id, manual: false))).value
    }

    @Test(.timeLimit(.minutes(1)))
    func concurrentRefreshIsDeduplicatedAndLateRemovalCannotPublish() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = MonitorGate<CodexUsageSnapshot>()
        var started = gate.started.makeAsyncIterator()
        let monitor = UsageMonitor(store: AccountStore(directory: root), fetch: { _ in await gate.wait() })
        let id = try #require(monitor.connect(.codex))
        let task = try #require(monitor.refresh(id))
        _ = await started.next()
        #expect(monitor.refresh(id) == nil)

        let removal = monitor.disconnect(id)
        var publishedLateSnapshot = false
        let observation = monitor.$accounts.sink { accounts in
            if accounts.first(where: { $0.id == id })?.snapshot != nil {
                publishedLateSnapshot = true
            }
        }
        defer { observation.cancel() }
        await gate.release(snapshot())
        await task.value
        await removal?.value

        #expect(!publishedLateSnapshot)
        #expect(monitor.accounts.isEmpty)
        #expect(try monitor.store.load().isEmpty)
        #expect(!FileManager.default.fileExists(
            atPath: root.appendingPathComponent("snapshots/\(id.uuidString).json").path
        ))
    }

    @Test @MainActor func renamePersistsAliasAndRejectsEmpty() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let monitor = UsageMonitor(store: AccountStore(directory: root))
        let id = try #require(monitor.connect(.codex))

        #expect(monitor.rename(id, to: "  업무용  "))
        #expect(monitor.accounts[0].profile.name == "업무용")
        #expect(try monitor.store.load()[0].name == "업무용")

        #expect(!monitor.rename(id, to: "   "))
        #expect(!monitor.rename(id, to: "업무용"))
        #expect(monitor.accounts[0].profile.name == "업무용")

        let restored = UsageMonitor(store: monitor.store)
        #expect(restored.accounts[0].profile.name == "업무용")
    }

    @Test(.timeLimit(.minutes(1)))
    func cancelThenShutdownWaitsForAlreadyCancelledWork() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let data = snapshot()
        let gate = MonitorGate<CodexUsageSnapshot>()
        var started = gate.started.makeAsyncIterator()
        let monitor = UsageMonitor(store: AccountStore(directory: root), fetch: { _ in await gate.wait() })
        let id = try #require(monitor.connect(.codex))
        let request = try #require(monitor.refresh(id))
        _ = await started.next()
        monitor.cancel(id)

        let cleanup = CleanupObservation()
        // Subscribe before shutdown. Cleanup can run on the main actor only after
        // shutdown actually suspends to drain the cancelled operation.
        let observation = monitor.$isShuttingDown.sink { shuttingDown in
            guard shuttingDown else { return }
            Task { @MainActor in
                cleanup.released = true
                await gate.release(data)
            }
        }
        defer { observation.cancel() }
        await monitor.stopAndWait()

        #expect(cleanup.released)
        await request.value
        #expect(monitor.accounts[0].snapshot == nil)
    }

    @Test func moveTakesTargetPositionAndPersistsOrder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AccountStore(directory: root)
        let profiles = ["개인", "업무", "예비"].map {
            AccountProfile(name: $0, homePath: root.path, isManaged: false, authentication: .oauth)
        }
        try store.save(profiles)
        let monitor = UsageMonitor(store: store)

        #expect(monitor.move(profiles[0].id, to: 2))
        #expect(monitor.accounts.map(\.profile.name) == ["업무", "예비", "개인"])
        #expect(try store.load().map(\.name) == ["업무", "예비", "개인"])

        #expect(monitor.move(profiles[2].id, to: 0))
        #expect(monitor.accounts.map(\.profile.name) == ["예비", "업무", "개인"])
        #expect(try store.load().map(\.name) == ["예비", "업무", "개인"])

        #expect(monitor.move(profiles[1].id, to: 1))
        #expect(monitor.accounts.map(\.profile.name) == ["예비", "업무", "개인"])
        #expect(!monitor.move(UUID(), to: 0))
        #expect(!monitor.move(profiles[0].id, to: 3))
    }
}

private final class MonitorClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date

    init(_ date: Date) { self.date = date }
    var now: Date { lock.withLock { date } }
    func advance(by interval: TimeInterval) {
        lock.withLock { date = date.addingTimeInterval(interval) }
    }
}

@MainActor
private final class CleanupObservation {
    var released = false
}

private actor MonitorResponses {
    let snapshot: CodexUsageSnapshot
    private var failing = false

    init(snapshot: CodexUsageSnapshot) { self.snapshot = snapshot }
    func fail() { failing = true }
    func succeed() { failing = false }
    func next() throws -> CodexUsageSnapshot {
        if failing { throw CodexBarError.processFailed }
        return snapshot
    }

}

private actor MonitorGate<Value: Sendable> {
    nonisolated let started: AsyncStream<Void>
    private let signal: AsyncStream<Void>.Continuation
    private var continuation: CheckedContinuation<Value, Never>?
    private(set) var callCount = 0

    init() {
        (started, signal) = AsyncStream.makeStream()
    }

    func wait() async -> Value {
        callCount += 1
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            signal.yield(())
        }
    }

    func release(_ value: Value) {
        continuation?.resume(returning: value)
        continuation = nil
        signal.finish()
    }

}
