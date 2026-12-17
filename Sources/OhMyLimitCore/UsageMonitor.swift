import CodexBarCore
import Combine
import Security
import Foundation

private let claudeCLICacheDuration: TimeInterval = 15 * 60

public struct AccountState: Identifiable, Sendable {
    public var profile: AccountProfile
    public var snapshot: CodexUsageSnapshot?
    public var isRefreshing = false
    public var error: String?
    public var id: UUID { profile.id }

    public init(profile: AccountProfile, snapshot: CodexUsageSnapshot? = nil, error: String? = nil) {
        self.profile = profile
        self.snapshot = snapshot
        self.error = error
    }

    public func isStale(at now: Date) -> Bool {
        guard let snapshot else { return false }
        // The Claude CLI may reuse its last result for 15 minutes. Allow two timer ticks.
        let threshold: TimeInterval = snapshot.source == .claudeCLI
            ? claudeCLICacheDuration + 60 : (profile.provider == .codex ? 150 : 660)
        let age = now.timeIntervalSince(snapshot.fetchedAt)
        // A future fetch time means the clock moved backward: the age is unknown.
        return error != nil || age < 0 || age > threshold
    }

    /// Snapshot windows the user chose to show, in server order. Falls back to every window when
    /// nothing is selected or none of the selected ids exists anymore (the server renamed models).
    public var visibleWindows: [CodexQuotaWindow] {
        let windows = snapshot?.windows ?? []
        guard let selected = profile.visibleWindowIDs.map(Set.init) else { return windows }
        let visible = windows.filter { selected.contains($0.id) }
        return visible.isEmpty ? windows : visible
    }

    /// Number of snapshot windows hidden by the current selection.
    public var hiddenWindowCount: Int {
        (snapshot?.windows.count ?? 0) - visibleWindows.count
    }

    public var menuWindow: CodexQuotaWindow? {
        let known = visibleWindows.filter(\.usageKnown)
        let weekly = known.filter(\.isWeekly)
        let preferred: CodexQuotaWindow?
        switch profile.provider {
        case .codex:
            let main = known.filter { $0.id.hasPrefix("codex.") }
            preferred = main.first(where: \.isWeekly) ?? main.first
        case .opencode:
            preferred = weekly.first ?? known.first
        case .antigravity:
            preferred = (weekly.isEmpty ? known : weekly).max { $0.usedPercent < $1.usedPercent }
        case .claude:
            preferred = known.first(where: { $0.id == "claude.weekly" })
                ?? known.first(where: { $0.id == "claude.session" })
        }
        // A selection that hides every window the rules prefer still shows a chosen one.
        return preferred ?? (hiddenWindowCount > 0 ? known.first : nil)
    }
}

@MainActor
public final class UsageMonitor: ObservableObject {
    public typealias Fetch = @Sendable (AccountProvider) async throws -> CodexUsageSnapshot

    @Published public private(set) var accounts: [AccountState] = []
    @Published public private(set) var notice: String?
    @Published public private(set) var isShuttingDown = false
    public let store: AccountStore

    private let fetch: Fetch
    private let clock: @Sendable () -> Date
    private var operations: [UUID: Task<Void, Never>] = [:]
    private var draining: [UUID: (id: UUID, task: Task<Void, Never>)] = [:]
    private var disconnecting: Set<UUID> = []
    private var generations: [UUID: UUID] = [:]
    private var retryDates: [UUID: Date] = [:]
    private var failures: [UUID: Int] = [:]
    private var claudeForegroundRetry = Set<UUID>()
    public private(set) var configurationReadable = true

    private struct CachedSnapshot: Codable {
        let homePath: String
        let snapshot: CodexUsageSnapshot
        let provider: AccountProvider?
        let authentication: AccountAuthentication?
    }

    public init(
        store: AccountStore,
        fetch: @escaping Fetch = { try await CodexBarClient().fetchUsage($0) },
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.fetch = fetch
        self.clock = clock
        do {
            accounts = try store.load().map { profile in
                var state = AccountState(profile: profile)
                guard profile.usesCodexBar else {
                    state.error = "이전 연결은 조회가 중단되었습니다. 설정에서 새 연결을 추가해 주세요."
                    return state
                }
                let file = store.directory.appendingPathComponent("snapshots/\(profile.id.uuidString).json")
                if FileManager.default.fileExists(atPath: file.path) {
                    do {
                        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                        let cached = try JSONDecoder().decode(CachedSnapshot.self, from: Data(contentsOf: file))
                        if cached.homePath == profile.homePath,
                           (cached.provider ?? .codex) == profile.provider,
                           (cached.authentication ?? .local) == profile.authentication,
                           cached.snapshot.source == .codexBar || cached.snapshot.source == .antigravityCLI
                            || (profile.provider == .claude && cached.snapshot.source == .claudeCLI) {
                            state.snapshot = cached.snapshot
                        }
                    } catch {
                        state.error = "이전 사용량을 읽지 못했습니다. 다시 조회해 주세요."
                    }
                }
                return state
            }
        } catch {
            configurationReadable = false
            notice = error.localizedDescription
        }
    }

    /// Keep retired profiles in Settings for removal without presenting them as live meters.
    public var activeAccounts: [AccountState] { accounts.filter { $0.profile.usesCodexBar } }

    public var isWorking: Bool { accounts.contains { $0.isRefreshing } }

    public func clearNotice() { notice = nil }

    @discardableResult
    public func connect(_ provider: AccountProvider) -> UUID? {
        guard configurationReadable else { return nil }
        if let existing = accounts.first(where: {
            $0.profile.provider == provider && $0.profile.usesCodexBar
        }) {
            return existing.id
        }
        do {
            let profile = AccountProfile(
                name: provider.displayName, homePath: FileManager.default.homeDirectoryForCurrentUser.path,
                isManaged: false, provider: provider, authentication: .codexBar
            )
            try store.save(accounts.map(\.profile) + [profile])
            accounts.append(AccountState(profile: profile))
            return profile.id
        } catch {
            notice = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    public func disconnect(_ id: UUID) -> Task<Void, Never>? {
        guard configurationReadable, !isShuttingDown, !disconnecting.contains(id) else { return nil }
        if let profile = accounts.first(where: { $0.id == id })?.profile,
           profile.authentication == .oauth {
            let provider = profile.provider
            cancel(id)
            disconnecting.insert(id)
            let pending = draining.values.filter { $0.id == id }.map(\.task)
            let generation = UUID()
            generations[id] = generation
            update(id) { $0.isRefreshing = true }
            let task = Task { [weak self] in
                defer {
                    self?.disconnecting.remove(id)
                    self?.finish(id, generation: generation)
                }
                for task in pending { await task.value }
                do {
                    // Explicit removal is the only remaining operation on pre-CodexBar credentials.
                    let status = await Task.detached {
                        SecItemDelete([
                            kSecClass as String: kSecClassGenericPassword,
                            kSecAttrService as String: "local.ohmylimit.\(provider.rawValue).oauth",
                            kSecAttrAccount as String: id.uuidString
                        ] as CFDictionary)
                    }.value
                    guard status == errSecSuccess || status == errSecItemNotFound else {
                        throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
                    }
                    guard let self else { return }
                    try self.store.save(self.accounts.filter { $0.id != id }.map(\.profile))
                    self.accounts.removeAll { $0.id == id }
                    self.invalidateCache(id)
                    self.retryDates[id] = nil
                    self.failures[id] = nil
                } catch {
                    self?.update(id) { $0.error = error.localizedDescription }
                }
            }
            operations[id] = task
            return task
        }
        do {
            try store.save(accounts.filter { $0.id != id }.map(\.profile))
            cancel(id)
            accounts.removeAll { $0.id == id }
            invalidateCache(id)
            retryDates[id] = nil
            failures[id] = nil
            claudeForegroundRetry.remove(id)
        } catch {
            notice = "연결을 해제하지 못했습니다. \(error.localizedDescription)"
        }
        return nil
    }

    /// Renames an account's display alias and persists it.
    @discardableResult
    public func rename(_ id: UUID, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = accounts.firstIndex(where: { $0.id == id }),
              accounts[index].profile.name != trimmed else { return false }
        var profiles = accounts.map(\.profile)
        profiles[index].name = trimmed
        do {
            try store.save(profiles)
            update(id) { $0.profile.name = trimmed }
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    /// Chooses which quota windows an account shows. nil, an empty set, or every window of the
    /// latest snapshot shows all windows and is stored as nil.
    @discardableResult
    public func setVisibleWindows(_ id: UUID, _ ids: Set<String>?) -> Bool {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return false }
        let all = Set(accounts[index].snapshot?.windows.map(\.id) ?? [])
        let selection = ids.flatMap { $0.isEmpty || $0 == all ? nil : Array($0).sorted() }
        guard accounts[index].profile.visibleWindowIDs != selection else { return true }
        var profiles = accounts.map(\.profile)
        profiles[index].visibleWindowIDs = selection
        do {
            try store.save(profiles)
            update(id) { $0.profile.visibleWindowIDs = selection }
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    public func move(_ id: UUID, to index: Int) -> Bool {
        guard configurationReadable, accounts.indices.contains(index),
              let from = accounts.firstIndex(where: { $0.id == id }) else { return false }
        if from == index { return true }
        var reordered = accounts
        reordered.insert(reordered.remove(at: from), at: index)
        do {
            try store.save(reordered.map(\.profile))
            accounts = reordered
            return true
        } catch {
            notice = "계정 순서를 저장하지 못했습니다. \(error.localizedDescription)"
            return false
        }
    }

    public func cancel(_ id: UUID) {
        let generation = generations.removeValue(forKey: id)
        if let task = operations.removeValue(forKey: id) {
            if let generation { draining[generation] = (id, task) }
            task.cancel()
        }
        update(id) {
            $0.isRefreshing = false
        }
    }

    public func stop() {
        for id in Array(operations.keys) { cancel(id) }
    }

    public func stopAndWait() async {
        isShuttingDown = true
        stop()
        let pending = draining.values.map(\.task)
        for task in pending { await task.value }
    }

    @discardableResult
    public func refreshAll(manual: Bool = true) -> [Task<Void, Never>] {
        accounts.compactMap { refresh($0.id, manual: manual) }
    }

    @discardableResult
    public func refresh(_ id: UUID, manual: Bool = true) -> Task<Void, Never>? {
        refresh(id, manual: manual, menuOpened: false)
    }

    /// Only a real menu click may retry a blocked background read with user interaction.
    @discardableResult
    public func refreshOnMenuOpen() -> [Task<Void, Never>] {
        activeAccounts.compactMap { refresh($0.id, manual: false, menuOpened: true) }
    }

    private func refresh(_ id: UUID, manual: Bool, menuOpened: Bool) -> Task<Void, Never>? {
        guard !isShuttingDown, !disconnecting.contains(id), operations[id] == nil,
              let state = accounts.first(where: { $0.id == id }), state.profile.usesCodexBar else { return nil }
        let foreground = manual || (menuOpened && state.profile.provider == .claude)
        if !manual {
            if let retry = retryDates[id], clock() < retry,
               !(foreground && claudeForegroundRetry.contains(id)) { return nil }
            if let snapshot = state.snapshot, state.error == nil {
                // A negative age means the clock moved backward; treat it as due.
                let now = clock()
                let age = now.timeIntervalSince(snapshot.fetchedAt)
                let cli = snapshot.source == .claudeCLI
                let interval = cli && !foreground ? claudeCLICacheDuration : Self.refreshInterval(for: state.profile.provider)
                let reset = cli && snapshot.windows.contains {
                    guard let date = $0.resetsAt else { return false }
                    return date > snapshot.fetchedAt && date <= now
                }
                if !reset, age >= 0, age < interval { return nil }
            }
        }
        claudeForegroundRetry.remove(id)
        let fetchUsage = fetch
        let pending = draining.values.filter { $0.id == id }.map(\.task)
        let generation = UUID()
        generations[id] = generation
        update(id) { $0.isRefreshing = true }
        let task = Task { [weak self] in
            defer { self?.finish(id, generation: generation) }
            do {
                for task in pending { await task.value }
                try Task.checkCancellation()
                let snapshot = try await ProviderInteractionContext.$current.withValue(
                    foreground ? .userInitiated : .background
                ) {
                    try await fetchUsage(state.profile.provider)
                }
                guard !Task.isCancelled, let self, self.generations[id] == generation else { return }
                self.update(id) {
                    $0.snapshot = snapshot
                    $0.error = nil
                }
                self.failures[id] = nil
                // A reused result must not trigger another provider call on every 30s tick.
                self.retryDates[id] = snapshot.source == .claudeCLI && snapshot.fetchedAt == state.snapshot?.fetchedAt
                    ? self.clock().addingTimeInterval(60) : nil
                self.cache(snapshot, profile: state.profile)
            } catch {
                guard !Task.isCancelled, let self, self.generations[id] == generation else { return }
                self.update(id) {
                    $0.error = error.localizedDescription
                }
                self.recordFailure(id, provider: state.profile.provider)
                if let failure = error as? CodexBarError {
                    switch failure {
                    case .claudeBackground, .claudeLogin:
                        if !foreground { self.claudeForegroundRetry.insert(id) }
                    case .claudeRateLimited(let date?):
                        self.retryDates[id] = max(self.retryDates[id] ?? self.clock(), date)
                    default: break
                    }
                }
            }
        }
        operations[id] = task
        return task
    }

    /// Automatic refresh interval for a healthy account.
    private static func refreshInterval(for provider: AccountProvider) -> TimeInterval {
        provider == .codex ? 45 : 300
    }

    private func recordFailure(_ id: UUID, provider: AccountProvider) {
        let count = min((failures[id] ?? 0) + 1, 5)
        failures[id] = count
        let delay = max(Self.refreshInterval(for: provider), min(60 * pow(2, Double(count - 1)), 900))
        retryDates[id] = clock().addingTimeInterval(delay)
    }

    private func update(_ id: UUID, _ body: (inout AccountState) -> Void) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        body(&accounts[index])
    }

    private func finish(_ id: UUID, generation: UUID) {
        draining[generation] = nil
        guard generations[id] == generation else { return }
        generations[id] = nil
        operations[id] = nil
        update(id) {
            $0.isRefreshing = false
        }
    }

    private func cache(_ snapshot: CodexUsageSnapshot, profile: AccountProfile) {
        do {
            let folder = store.directory.appendingPathComponent("snapshots", isDirectory: true)
            try AccountStore.preparePrivateDirectory(store.directory)
            try AccountStore.preparePrivateDirectory(folder)
            let file = folder.appendingPathComponent("\(profile.id.uuidString).json")
            let data = try JSONEncoder().encode(CachedSnapshot(
                homePath: profile.homePath, snapshot: snapshot, provider: profile.provider,
                authentication: profile.authentication
            ))
            try AccountStore.writePrivate(data, to: file)
        } catch {
            notice = "사용량은 조회했지만 로컬 캐시를 저장하지 못했습니다."
        }
    }

    private func invalidateCache(_ id: UUID) {
        let file = store.directory.appendingPathComponent("snapshots/\(id.uuidString).json")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            try FileManager.default.removeItem(at: file)
        } catch {
            notice = "이전 계정의 로컬 캐시를 삭제하지 못했습니다."
        }
    }
}
