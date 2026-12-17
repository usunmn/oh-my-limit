import CodexBarCore
import Foundation

enum CodexBarError: Error, LocalizedError, Equatable {
    case processFailed, malformedResponse, agyUnavailable
    case openCodeLogin, openCodeSubscription
    case openCodeNetwork, openCodeResponse, openCodeServer(Int?)
    case claudeBackground, claudeLogin, claudeNetwork, claudeResponse, claudeUnavailable
    case claudeRateLimited(Date?)

    var errorDescription: String? {
        switch self {
        case .claudeBackground: "Claude 자동 조회에 실패했습니다. 반복되면 설정에서 ‘Claude Code로 조회’를 확인하세요."
        case .claudeLogin: "Claude 인증을 확인할 수 없습니다. Claude Code 로그인과 키체인 접근 권한을 확인하세요."
        case .claudeNetwork: "Claude 서버에 연결하지 못했습니다. 잠시 후 다시 시도하세요."
        case .claudeResponse: "Claude 사용량 응답을 읽지 못했습니다."
        case .claudeUnavailable: "Claude Code를 찾지 못했습니다. 설치 상태를 확인하거나 ‘Claude Code로 조회’를 끄세요."
        case .claudeRateLimited: "Claude 요청 한도에 도달했습니다. 잠시 후 자동으로 다시 확인합니다."
        case .processFailed: "사용량 조회에 실패했습니다. 서비스 로그인과 접근 권한을 확인해 주세요."
        case .malformedResponse: "이 서비스의 사용량을 확인할 수 없습니다."
        case .agyUnavailable: "agy 1.5.22 이상에서 로그인한 뒤 터미널에서 agy usage --json을 확인해 주세요."
        case .openCodeLogin: "OpenCode CLI에서 OpenCode Go 계정으로 다시 로그인한 뒤 새로고침하세요. Zen 종량제는 브라우저에서 opencode.ai에 로그인하세요."
        case .openCodeSubscription: "현재 OpenCode 계정의 Go 구독 상태를 확인해 주세요."
        case .openCodeNetwork: "OpenCode Go 서버에 연결하지 못했습니다. 네트워크를 확인해 주세요."
        case .openCodeResponse: "OpenCode Go 사용량 응답을 읽을 수 없습니다. OpenCode CLI 버전을 확인해 주세요."
        case .openCodeServer(let status):
            "OpenCode Go 서버가 조회를 거부했습니다." + (status.map { " (HTTP \($0))" } ?? "")
        }
    }

    static func claude(_ error: Error, background: Bool) -> Self {
        if case let ClaudeOAuthFetchError.rateLimited(date) = error { return .claudeRateLimited(date) }
        if ClaudeUsageError.isClaudeOAuthUsageRateLimit(error) { return .claudeRateLimited(nil) }
        switch error {
        case is URLError, is ClaudeWebFetchStrategyError, ClaudeStatusProbeError.timedOut,
             ClaudeOAuthFetchError.networkError, ClaudeOAuthFetchError.serverError:
            return .claudeNetwork
        case ClaudeUsageError.parseFailed, ClaudeStatusProbeError.parseFailed, ClaudeOAuthFetchError.invalidResponse:
            return .claudeResponse
        case ClaudeStatusProbeError.claudeNotInstalled, ClaudeUsageError.claudeNotInstalled:
            return .claudeUnavailable
        case ClaudeOAuthFetchError.unauthorized, is ClaudeOAuthCredentialsError, ClaudeStatusProbeError.authenticationFailed:
            return .claudeLogin
        default: return background ? .claudeBackground : .processFailed
        }
    }
}

extension AccountProvider {
    var descriptor: ProviderDescriptor {
        switch self {
        case .codex: CodexProviderDescriptor.descriptor
        case .claude: ClaudeProviderDescriptor.descriptor
        case .antigravity: AntigravityProviderDescriptor.descriptor
        case .opencode: OpenCodeGoProviderDescriptor.descriptor
        }
    }

    var sourceMode: ProviderSourceMode {
        switch self {
        case .antigravity: .cli
        case .opencode: .api
        case .codex, .claude: .auto
        }
    }
}

public struct CodexBarClient: Sendable {
    public static let claudeCLIKey = "claude.useCLI"
    private let browserDetection = BrowserDetection()

    private let useClaudeCLI: Bool

    public init(useClaudeCLI: Bool = UserDefaults.standard.bool(forKey: CodexBarClient.claudeCLIKey)) {
        self.useClaudeCLI = useClaudeCLI
    }

    func context(for provider: AccountProvider,
                 environment: [String: String] = ProcessInfo.processInfo.environment,
                 source: ProviderSourceMode? = nil) -> ProviderFetchContext {
        var env = environment.filter { !$0.key.hasPrefix("DYLD_") }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = "\(path):/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:\(home)/.antigravity/bin"
        return ProviderFetchContext(
            runtime: .app, sourceMode: source ?? (provider == .claude && useClaudeCLI ? .cli : provider.sourceMode),
            includeCredits: true, requiresOptionalUsageCompleteness: true,
            webTimeout: 30, webDebugDumpHTML: false, verbose: false,
            env: env, settings: nil, fetcher: UsageFetcher(environment: env),
            claudeFetcher: ClaudeUsageFetcher(browserDetection: browserDetection, environment: env,
                                              runtime: .app, dataSource: .auto),
            browserDetection: browserDetection)
    }

    public func fetchUsage(_ provider: AccountProvider) async throws -> CodexUsageSnapshot {
        try Task.checkCancellation()
        let request = context(for: provider)
        if provider == .opencode {
            do {
                if let snapshot = try await OpenCodeLimits.fetch(environment: request.env) { return snapshot }
            } catch {
                try Task.checkCancellation()
                if error is CancellationError { throw error }
                // Older CLIs lack the usage route. Keep the CodexBarCore API fallback.
            }
        }
        let result: ProviderFetchResult
        do {
            result = try await provider.descriptor.fetch(context: request)
        } catch let error as OpenCodeGoUsageError {
            try Task.checkCancellation()
            // Never replace a failed Go request with another account's browser usage.
            switch error {
            case .invalidCredentials: throw CodexBarError.openCodeLogin
            case .noSubscription: throw CodexBarError.openCodeSubscription
            case .networkError: throw CodexBarError.openCodeNetwork
            case .parseFailed: throw CodexBarError.openCodeResponse
            case .apiError(let message):
                let status = message.hasPrefix("HTTP ") ? Int(message.dropFirst(5).prefix(3)) : nil
                throw CodexBarError.openCodeServer(status)
            }
        } catch {
            try Task.checkCancellation()
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            if provider == .claude {
                if useClaudeCLI, case ProviderFetchError.noAvailableStrategy = error {
                    throw CodexBarError.claudeUnavailable
                }
                throw CodexBarError.claude(error, background: ProviderInteractionContext.current == .background)
            }
            if provider == .opencode && error is URLError { throw CodexBarError.openCodeNetwork }
            guard provider == .opencode, error is any LocalizedError, !(error is URLError) else {
                throw provider == .antigravity ? CodexBarError.agyUnavailable : CodexBarError.processFailed
            }
            // The pinned core reports missing CLI login with an internal settings error.
            // Retain the existing web path for browser-only and pay-as-you-go users.
            do {
                result = try await OpenCodeProviderDescriptor.descriptor.fetch(
                    context: context(for: .opencode, source: .web))
            } catch {
                try Task.checkCancellation()
                if error is CancellationError { throw error }
                throw CodexBarError.openCodeLogin
            }
        }
        try Task.checkCancellation()
        return try Self.snapshot(result, provider: provider)
    }

    static func snapshot(_ result: ProviderFetchResult, provider: AccountProvider) throws -> CodexUsageSnapshot {
        if provider == .antigravity && result.strategyID != "antigravity.cli-usage" {
            throw CodexBarError.malformedResponse
        }
        let descriptor = provider == .opencode && result.strategyID == "opencode.web"
            ? OpenCodeProviderDescriptor.descriptor : provider.descriptor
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
            // Subscription renewal is a date, not a zero-percent quota.
            let renewal = provider == .opencode && extra.id == "renewal"
            try append(extra.window, id: id, label: extra.title, known: extra.usageKnown && !renewal)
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
        let source: UsageSource = switch provider {
        case .antigravity: .antigravityCLI
        case .claude where result.strategyID == "claude.cli": .claudeCLI
        default: .codexBar
        }
        return CodexUsageSnapshot(identity: identity, windows: windows, credits: credits,
                                  fetchedAt: result.observedAt ?? usage.updatedAt,
                                  source: source)
    }
}
