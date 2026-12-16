import CodexBarCore
import Foundation
import Testing
@testable import OhMyLimitCore

@Suite struct CodexBarClientTests {
    private func result(_ usage: UsageSnapshot, strategy: String = "test") -> ProviderFetchResult {
        ProviderFetchResult(usage: usage, credits: nil, dashboard: nil, sourceLabel: "cli",
                            strategyID: strategy, strategyKind: .cli)
    }

    @Test func antigravityResolvesOnlyOfficialCLI() async {
        let provider = AccountProvider.antigravity
        let context = CodexBarClient().context(for: provider)
        let strategies = await provider.descriptor.fetchPlan.pipeline.resolveStrategies(context)
        #expect(context.sourceMode == .cli)
        #expect(strategies.map { $0.id } == ["antigravity.cli-usage"])
    }

    @Test func providerEnvironmentDropsLoaderOverrides() {
        let context = CodexBarClient().context(for: .antigravity, environment: [
            "DYLD_LIBRARY_PATH": "/fixture", "ANTIGRAVITY_CLI_PATH": "/fixture/agy",
        ])
        #expect(context.env["DYLD_LIBRARY_PATH"] == nil)
        #expect(context.env["ANTIGRAVITY_CLI_PATH"] == "/fixture/agy")
    }

    @Test func antigravityUsesNamedBucketsWithoutDuplicatingRepresentatives() throws {
        let primary = RateWindow(usedPercent: 25, windowMinutes: 300, resetsAt: nil, resetDescription: nil)
        let usage = UsageSnapshot(primary: primary, secondary: nil, extraRateWindows: [
            NamedRateWindow(id: "antigravity-quota-summary-gemini-5h", title: "Gemini", window: primary),
            NamedRateWindow(id: "disabled", title: "Unknown", window: primary, usageKnown: false)
        ], updatedAt: Date())
        let report = result(usage, strategy: "antigravity.cli-usage")
        let snapshot = try CodexBarClient.snapshot(report, provider: .antigravity)
        #expect(snapshot.windows.map(\.id) == ["gemini-5h", "extra.disabled"])
        #expect(snapshot.windows.last?.usageKnown == false)
        #expect(snapshot.source == .antigravityCLI)
        #expect(throws: CodexBarError.malformedResponse) {
            try CodexBarClient.snapshot(result(usage), provider: .antigravity)
        }
    }

    @Test(arguments: [AccountProvider.codex, .claude, .opencode])
    func standardWindows(_ provider: AccountProvider) throws {
        let context = CodexBarClient().context(for: provider)
        #expect(context.sourceMode == .auto)
        #expect(provider.descriptor.id.rawValue == provider.rawValue)
        let date = Date()
        let usage = UsageSnapshot(
            primary: RateWindow(usedPercent: 0, windowMinutes: 300, resetsAt: nil,
                                resetDescription: nil, isSyntheticPlaceholder: true),
            secondary: RateWindow(usedPercent: 104, windowMinutes: 10080, resetsAt: date, resetDescription: nil),
            updatedAt: date)
        let snapshot = try CodexBarClient.snapshot(result(usage), provider: provider)
        #expect(snapshot.windows.count == 1)
        #expect(snapshot.windows.first?.resetsAt == date)
        let profile = AccountProfile(name: "Test", homePath: "/", isManaged: false, provider: provider)
        #expect(AccountState(profile: profile, snapshot: snapshot).menuWindow?.usedPercent == 104)
    }

    @Test func spendWithoutLimitIsNotAPercentage() throws {
        let cost = ProviderCostSnapshot(used: 12.34, limit: 0, currencyCode: "USD",
                                        period: "Last 30 days", updatedAt: Date())
        let usage = UsageSnapshot(primary: nil, secondary: nil, providerCost: cost, updatedAt: Date())
        let snapshot = try CodexBarClient.snapshot(result(usage), provider: .opencode)
        #expect(snapshot.windows.isEmpty)
        #expect(snapshot.credits == "Last 30 days · 12.34 USD")
    }
}
