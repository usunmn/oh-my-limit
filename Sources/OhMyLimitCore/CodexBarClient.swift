import CodexBarCore
import Foundation

enum CodexBarError: Error, LocalizedError, Equatable {
    case processFailed, malformedResponse, agyUnavailable

    var errorDescription: String? {
        switch self {
        case .processFailed: "사용량 조회에 실패했습니다. 서비스 로그인과 접근 권한을 확인해 주세요."
        case .malformedResponse: "이 서비스의 사용량을 확인할 수 없습니다."
        case .agyUnavailable: "agy 1.5.22 이상에서 로그인한 뒤 터미널에서 agy usage --json을 확인해 주세요."
        }
    }
}

extension AccountProvider {
    var descriptor: ProviderDescriptor {
        switch self {
        case .codex: CodexProviderDescriptor.descriptor
        case .claude: ClaudeProviderDescriptor.descriptor
        case .antigravity: AntigravityProviderDescriptor.descriptor
        case .opencode: OpenCodeProviderDescriptor.descriptor
        }
    }
}

public struct CodexBarClient: Sendable {
    private let browserDetection = BrowserDetection()

    public init() {}

    func context(for provider: AccountProvider,
                 environment: [String: String] = ProcessInfo.processInfo.environment) -> ProviderFetchContext {
        var env = environment.filter { !$0.key.hasPrefix("DYLD_") }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = "\(path):/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:\(home)/.antigravity/bin"
        return ProviderFetchContext(
            runtime: .app, sourceMode: provider == .antigravity ? .cli : .auto,
            includeCredits: true, requiresOptionalUsageCompleteness: true,
            webTimeout: 30, webDebugDumpHTML: false, verbose: false,
            env: env, settings: nil, fetcher: UsageFetcher(environment: env),
            claudeFetcher: ClaudeUsageFetcher(browserDetection: browserDetection, environment: env,
                                              runtime: .app, dataSource: .auto),
            browserDetection: browserDetection)
    }

    public func fetchUsage(_ provider: AccountProvider) async throws -> CodexUsageSnapshot {
        try Task.checkCancellation()
        let result: ProviderFetchResult
        do {
            result = try await provider.descriptor.fetch(context: context(for: provider))
        } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw error }
            throw provider == .antigravity ? CodexBarError.agyUnavailable : CodexBarError.processFailed
        }
        try Task.checkCancellation()
        return try Self.snapshot(result, provider: provider)
    }

    static func snapshot(_ result: ProviderFetchResult, provider: AccountProvider) throws -> CodexUsageSnapshot {
        if provider == .antigravity && result.strategyID != "antigravity.cli-usage" {
            throw CodexBarError.malformedResponse
        }
        let descriptor = provider.descriptor
        let usage = result.usage.scoped(to: descriptor.id)
        let labels = descriptor.presentation.rateWindowLabels(metadata: descriptor.metadata, snapshot: usage)
        var windows: [CodexQuotaWindow] = []
        func append(_ window: RateWindow, id: String, label: String, known: Bool = true) throws {
            guard !window.isSyntheticPlaceholder else { return }
            guard !id.isEmpty, !windows.contains(where: { $0.id == id }),
                  window.usedPercent.isFinite, window.usedPercent >= 0 else { throw CodexBarError.malformedResponse }
            windows.append(CodexQuotaWindow(id: id, label: label, usedPercent: window.usedPercent,
                windowDurationMins: window.windowMinutes, resetsAt: window.resetsAt,
                usageKnown: known, resetDescription: window.resetDescription))
        }

        let extras = usage.extraRateWindows ?? []
        // Antigravity's primary and secondary are representatives of the named buckets.
        if provider != .antigravity || extras.isEmpty {
            for (key, item, label) in [("primary", usage.primary, labels.primary),
                                       ("secondary", usage.secondary, labels.secondary),
                                       ("tertiary", usage.tertiary, labels.tertiary)] {
                guard let item else { continue }
                var id = "\(provider.rawValue).\(key)"
                if provider == .claude && key != "tertiary" {
                    id = key == "primary" ? "claude.session" : "claude.weekly"
                }
                try append(item, id: id, label: item.title ?? label)
            }
        }
        for extra in extras {
            let prefix = "antigravity-quota-summary-"
            let id = provider == .antigravity && extra.id.hasPrefix(prefix)
                ? String(extra.id.dropFirst(prefix.count)) : "extra.\(extra.id)"
            try append(extra.window, id: id, label: extra.title, known: extra.usageKnown)
        }

        var credits: String?
        if let value = result.credits, value.balanceReadSucceeded {
            credits = String(format: "%.2f", value.remaining)
        }
        if let cost = usage.providerCost {
            var amount = String(format: "%.2f", cost.used)
            if cost.limit > 0 { amount += String(format: " / %.2f", cost.limit) }
            var detail = [cost.period, "\(amount) \(cost.currencyCode)"].compactMap { $0 }.joined(separator: " · ")
            if let balance = cost.balance { detail += String(format: " · 잔액 %.2f", balance) }
            credits = detail
        }
        guard !windows.isEmpty || credits != nil else { throw CodexBarError.malformedResponse }
        let identity = CodexIdentity(email: usage.accountEmail(for: descriptor.id),
                                     planType: usage.loginMethod(for: descriptor.id))
        return CodexUsageSnapshot(identity: identity, windows: windows, credits: credits,
                                  fetchedAt: result.observedAt ?? usage.updatedAt,
                                  source: provider == .antigravity ? .antigravityCLI : .codexBar)
    }
}
