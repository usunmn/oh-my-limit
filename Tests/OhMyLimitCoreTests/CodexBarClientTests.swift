import CodexBarCore
import Foundation
import Testing
@testable import OhMyLimitCore

@Suite struct CodexBarClientTests {
    @Test func openCodeCLIReportsTheActiveWorkspace() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let binary = directory.appendingPathComponent("opencode")
        let script = #"""
        #!/bin/sh
        [ "$*" = "api GET /api/experimental/usage/limits" ] || exit 1
        echo '{"location":{},"data":{"workspace":{"name":"Private"},"go":{
          "rolling":{"percent":1,"limited":false,"resetsAt":1800000000123},
          "weekly":{"percent":42,"limited":false,"resetsAt":1800100000000},
          "monthly":{"percent":100,"limited":true,"resetsAt":1800200000000}}}}'
        """#
        try Data(script.utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        let result = try await OpenCodeLimits.fetch(environment: ["PATH": directory.path])
        let snapshot = try #require(result)
        #expect(snapshot.windows.map(\.id) == ["opencode.primary", "opencode.secondary", "opencode.tertiary"])
        #expect(snapshot.windows.map(\.usedPercent) == [1, 42, 100])
        #expect(snapshot.windows.first?.resetsAt == Date(timeIntervalSince1970: 1800000000.123))
        #expect(snapshot.identity == CodexIdentity(planType: "OpenCode Go"))
    }

    @Test func missingGoLimitsAreNotZeroUsage() throws {
        #expect(try OpenCodeLimits.parse(Data(#"{"data":null}"#.utf8)) == nil)
        #expect(try OpenCodeLimits.parse(Data(#"{"data":{"budgets":[]}}"#.utf8)) == nil)
        let invalid = Data(#"{"data":{"go":{"rolling":{"percent":101,"resetsAt":1800000000000}}}}"#.utf8)
        #expect(throws: CodexBarError.malformedResponse) { try OpenCodeLimits.parse(invalid) }
    }

    private func result(_ usage: UsageSnapshot, strategy: String = "test") -> ProviderFetchResult {
        ProviderFetchResult(usage: usage, credits: nil, dashboard: nil, sourceLabel: "cli",
                            strategyID: strategy, strategyKind: .cli)
    }

    @Test func antigravityResolvesOnlyOfficialCLI() async {
        let provider = AccountProvider.antigravity
        let context = CodexBarClient(useClaudeCLI: false).context(for: provider)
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

    @Test func openCodeGoUsesCLIBackedAPIWithoutLocalEstimates() async throws {
        let provider = AccountProvider.opencode
        let context = CodexBarClient().context(for: provider, environment: [:])
        #expect(provider.descriptor.id == .opencodego)
        #expect(context.sourceMode == .api)
        let strategies = await provider.descriptor.fetchPlan.pipeline.resolveStrategies(context)
        #expect(strategies.map { $0.id } == ["opencodego.api"])
        let now = Date()
        let go = OpenCodeGoUsageSnapshot(
            hasMonthlyUsage: true, rollingUsagePercent: 12, weeklyUsagePercent: 34, monthlyUsagePercent: 56,
            rollingResetInSec: 600, weeklyResetInSec: 7200, monthlyResetInSec: 86400,
            renewsAt: now.addingTimeInterval(86400), updatedAt: now)
        let snapshot = try CodexBarClient.snapshot(result(go.toUsageSnapshot(), strategy: "opencodego.api"),
                                                  provider: provider)
        let quotas = snapshot.windows.filter(\.usageKnown)
        #expect(quotas.map(\.usedPercent) == [12, 34, 56])
        #expect(quotas.compactMap(\.windowDurationMins) == [300, 10080, 43200])
        #expect(quotas.last?.label == "Monthly")
        #expect(quotas.first?.resetsAt == now.addingTimeInterval(600))
        let profile = AccountProfile(name: "Go", homePath: "/", isManaged: false, provider: provider)
        #expect(AccountState(profile: profile, snapshot: snapshot).menuWindow?.usedPercent == 34)
    }

    @Test(arguments: [AccountProvider.codex, .claude])
    func standardWindows(_ provider: AccountProvider) throws {
        let context = CodexBarClient(useClaudeCLI: false).context(for: provider)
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

    @Test func explicitClaudeCLIIsScopedAndMarked() throws {
        let client = CodexBarClient(useClaudeCLI: true)
        #expect(client.context(for: .claude).sourceMode == .cli)
        #expect(client.context(for: .codex).sourceMode == .auto)
        let window = RateWindow(usedPercent: 0, windowMinutes: 300, resetsAt: nil, resetDescription: nil)
        let usage = UsageSnapshot(primary: window, secondary: nil, updatedAt: Date())
        let snapshot = try CodexBarClient.snapshot(result(usage, strategy: "claude.cli"), provider: .claude)
        #expect(snapshot.source == .claudeCLI)
        #expect(snapshot.fetchedAt == usage.updatedAt)
    }

    @Test func claudeErrorsAreSanitized() {
        let date = Date()
        #expect(CodexBarError.claude(ClaudeOAuthFetchError.rateLimited(retryAfter: date),
                                    background: true) == .claudeRateLimited(date))
        #expect(CodexBarError.claude(ClaudeStatusProbeError.parseFailed("private"),
                                    background: true) == .claudeResponse)
        #expect(CodexBarError.claude(URLError(.timedOut), background: true) == .claudeNetwork)
    }

    @Test func spendWithoutLimitIsNotAPercentage() throws {
        let cost = ProviderCostSnapshot(used: 12.34, limit: 0, currencyCode: "USD",
                                        period: "Last 30 days", updatedAt: Date())
        let usage = UsageSnapshot(primary: nil, secondary: nil, providerCost: cost, updatedAt: Date())
        let snapshot = try CodexBarClient.snapshot(result(usage, strategy: "opencode.web"), provider: .opencode)
        #expect(snapshot.windows.isEmpty)
        #expect(snapshot.credits == "Last 30 days · 12.34 USD")
    }
}
