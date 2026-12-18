import Foundation

public struct AccountState: Sendable {
    public let account: AccountID
    public let name: String
    public let snapshot: LimitSnapshot?
    /// z. B. "Login abgelaufen – Claude einmal starten"
    public let problem: String?
    public init(account: AccountID, name: String, snapshot: LimitSnapshot?, problem: String?) {
        self.account = account; self.name = name; self.snapshot = snapshot; self.problem = problem
    }
}

@MainActor public protocol RefreshSink: AnyObject, Sendable {
    /// A refresh cycle (automatic or manual) has started.
    func cycleStarted()
    /// Pushed twice per cycle: first with `isIndexing == true` right after the limits were fetched (totals as
    /// stored before this cycle's log index), then with `isIndexing == false` once the index has run.
    func update(accounts: [AccountState], totals: Totals, at: Date, isIndexing: Bool)
}

public protocol LimitProvider: Sendable {
    var account: AccountID { get }
    var name: String { get }
    /// `manual`: user-triggered refresh; providers that throttle themselves should fetch anyway.
    func fetch(now: Date, manual: Bool) async throws -> LimitSnapshot
}

public protocol LogIndexing: Sendable { func run() async throws -> Int }
extension LogIndexer: LogIndexing {}

public protocol ClaudeLimitsFetching: Sendable {
    func fetch(_ account: ClaudeAccount, now: Date) async throws -> LimitSnapshot
}
extension ClaudeLimitsClient: ClaudeLimitsFetching {}

/// Runs one refresh cycle (fetch limits → store snapshots → push → index logs → push again),
/// every `interval` and on demand. Limits are pushed before indexing so a long first index (~1 min)
/// does not leave the popover empty. Concurrent `refreshNow()` calls share one in-flight cycle.
public actor Refresher {
    private let indexer: any LogIndexing
    private let store: Store
    private let aggregator: Aggregator
    private let claude: any ClaudeLimitsFetching
    private var accounts: [ClaudeAccount]
    private let extraProviders: [any LimitProvider]
    private let zeroSub: @Sendable () -> ZeroSubData
    private let now: @Sendable () -> Date

    private var sink: RefreshSink?
    private var inFlight: Task<Void, Never>?
    private var loop: Task<Void, Never>?
    /// Terminal: once stopped, a refresher neither starts nor runs cycles again.
    private var stopped = false
    /// Last successfully computed totals; reused when a totals query fails.
    private var lastTotals: Totals?
    /// Config dirs whose keychain access was denied. Automatic cycles skip them (no prompt every 5 min);
    /// only a manual refresh asks the keychain again.
    private var keychainDenied: Set<String> = []
    /// A manual refresh asked to retry denied accounts; consumed by the next cycle that starts.
    private var retryDenied = false
    private var lastExtraStates: [AccountState]?

    private static let codexID = AccountID(provider: .codex, key: "codex")
    /// A ZeroSub reading at most this old replaces Usagebar's own Claude usage request.
    static let zeroSubMaxAge: TimeInterval = 600

    public init(indexer: any LogIndexing, store: Store, aggregator: Aggregator,
                claude: any ClaudeLimitsFetching, accounts: [ClaudeAccount],
                extraProviders: [any LimitProvider],
                zeroSub: @escaping @Sendable () -> ZeroSubData = { ZeroSubData() },
                now: @escaping @Sendable () -> Date = Date.init) {
        self.indexer = indexer; self.store = store; self.aggregator = aggregator
        self.claude = claude; self.accounts = accounts; self.extraProviders = extraProviders
        self.zeroSub = zeroSub
        self.now = now
    }

    /// `manual`: user-triggered; also retries accounts whose keychain access was denied.
    public func refreshNow(manual: Bool = false) async {
        if stopped { return }
        if manual { retryDenied = true }
        if let running = inFlight {
            await running.value
            // The joined cycle may have started before this manual request and skipped denied accounts.
            guard manual, retryDenied, !keychainDenied.isEmpty, !stopped else { return }
        }
        let task = Task { await self.runCycle() }
        inFlight = task
        await task.value
        if inFlight == task { inFlight = nil }
    }

    public func start(sink: RefreshSink, interval: Duration = .seconds(300)) {
        guard !stopped else { return }
        loop?.cancel()
        self.sink = sink
        loop = Task { [weak self] in
            while !Task.isCancelled, await self?.isStopped == false {
                await self?.refreshNow()
                try? await Task.sleep(for: interval)
            }
        }
    }

    private var isStopped: Bool { stopped }

    /// Replaces the account list (e.g. after a rename) for subsequent cycles.
    public func setAccounts(_ accounts: [ClaudeAccount]) { self.accounts = accounts }

    /// Cancels the loop, detaches the sink and waits for a cycle that is already running.
    public func stop() async {
        stopped = true
        loop?.cancel()
        loop = nil
        sink = nil
        if let inFlight { await inFlight.value }
    }

    // MARK: - Cycle

    private func runCycle() async {
        let retry = retryDenied
        retryDenied = false
        if let sink { await sink.cycleStarted() }
        let taken = now()
        let zs = zeroSub()
        let claudeStates = await fetchClaude(taken, retryDenied: retry, zeroSub: zs)
        // Extra providers can be slow (agy takes ~10 s): they run alongside the index and the first push shows
        // their previous state.
        await push(claudeStates + codexStates(zs) + pendingExtraStates(), at: taken, isIndexing: true)
        async let extras = fetchExtra(taken, manual: retry)
        _ = try? await indexer.run()
        let extraStates = await extras
        lastExtraStates = extraStates
        // Codex limits come from its logs, so its state is re-read after indexing.
        await push(claudeStates + codexStates(zs) + extraStates, at: now(), isIndexing: false)
    }

    private func push(_ states: [AccountState], at: Date, isIndexing: Bool) async {
        if let totals = try? aggregator.totals(now: at) { lastTotals = totals }
        let totals = lastTotals ?? Totals(today: Money(), week: Money(), byProviderToday: [:])
        if let sink { await sink.update(accounts: states, totals: totals, at: at, isIndexing: isIndexing) }
    }

    /// A fresh, error-free ZeroSub reading is used as is (no keychain, no request); otherwise the account's
    /// usage is requested with its own OAuth token.
    private func fetchClaude(_ at: Date, retryDenied: Bool, zeroSub: ZeroSubData) async -> [AccountState] {
        let accounts = self.accounts
        let claude = self.claude
        let skipped = retryDenied ? [] : keychainDenied
        let fromZeroSub: [Int: LimitSnapshot] = Dictionary(uniqueKeysWithValues: accounts.enumerated().compactMap { i, account in
            guard let reading = zeroSub.account(for: account.id)?.reading, reading.error == nil,
                  !reading.windows.isEmpty, at.timeIntervalSince(reading.fetchedAt) <= Self.zeroSubMaxAge else { return nil }
            return (i, reading.snapshot(account: account.id))
        })
        let results = await withTaskGroup(of: (Int, Result<LimitSnapshot, any Error>).self) { group in
            for (i, account) in accounts.enumerated() {
                group.addTask {
                    if let snapshot = fromZeroSub[i] { return (i, .success(snapshot)) }
                    if skipped.contains(account.configDir) { return (i, .failure(ClaudeLimitsError.keychainDenied)) }
                    return (i, await Result { try await claude.fetch(account, now: at) })
                }
            }
            var out: [Int: Result<LimitSnapshot, any Error>] = [:]
            for await (i, r) in group { out[i] = r }
            return out
        }
        for (i, account) in accounts.enumerated() where fromZeroSub[i] == nil {
            if case .failure(ClaudeLimitsError.keychainDenied) = results[i]! {
                keychainDenied.insert(account.configDir)
            } else {
                keychainDenied.remove(account.configDir)
            }
        }
        return accounts.enumerated().map { i, account in
            state(account: account.id, name: account.name, result: results[i]!) { Self.claudeProblem($0) }
        }
    }

    /// Previous cycle's extra states, else the last stored snapshot without a problem.
    private func pendingExtraStates() -> [AccountState] {
        if let lastExtraStates { return lastExtraStates }
        return extraProviders.map { provider in
            AccountState(account: provider.account, name: provider.name,
                         snapshot: (try? store.latestSnapshot(account: provider.account)) ?? nil, problem: nil)
        }
    }

    private func fetchExtra(_ at: Date, manual: Bool) async -> [AccountState] {
        let results = await withTaskGroup(of: (Int, Result<LimitSnapshot, any Error>).self) { group in
            for (i, provider) in extraProviders.enumerated() {
                group.addTask { (i, await Result { try await provider.fetch(now: at, manual: manual) }) }
            }
            var out: [Int: Result<LimitSnapshot, any Error>] = [:]
            for await (i, r) in group { out[i] = r }
            return out
        }
        return extraProviders.enumerated().map { i, provider in
            state(account: provider.account, name: provider.name, result: results[i]!) { error in
                (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func state(account: AccountID, name: String, result: Result<LimitSnapshot, any Error>,
                       problem: (any Error) -> String) -> AccountState {
        switch result {
        case .success(let snapshot):
            insertIfNew(snapshot)
            return AccountState(account: account, name: name, snapshot: snapshot, problem: nil)
        case .failure(let error):
            let last = (try? store.latestSnapshot(account: account)) ?? nil
            let stale = last.map { LimitSnapshot(account: $0.account, takenAt: $0.takenAt, windows: $0.windows, stale: true) }
            return AccountState(account: account, name: name, snapshot: stale, problem: problem(error))
        }
    }

    /// ZeroSub readings may repeat across cycles; store each one once.
    private func insertIfNew(_ snapshot: LimitSnapshot) {
        let last = (try? store.latestSnapshot(account: snapshot.account)) ?? nil
        if last?.takenAt != snapshot.takenAt { try? store.insert(snapshot) }
    }

    /// Main Codex account (limits from its logs or a newer ZeroSub reading), then further Codex logins from ZeroSub.
    private func codexStates(_ zeroSub: ZeroSubData) -> [AccountState] {
        let main = zeroSub.account(for: Self.codexID)
        var snapshot = (try? store.latestSnapshot(account: Self.codexID)) ?? nil
        if let reading = main?.reading, reading.error == nil, !reading.windows.isEmpty,
           snapshot.map({ reading.fetchedAt > $0.takenAt }) ?? true {
            let fresh = reading.snapshot(account: Self.codexID)
            insertIfNew(fresh)
            snapshot = fresh
        }
        var states = [AccountState(account: Self.codexID, name: main?.label ?? "Codex", snapshot: snapshot,
                                   problem: snapshot == nil ? "Noch keine Codex-Nutzung" : nil)]
        for extra in zeroSub.accounts where extra.account.provider == .codex && extra.account != Self.codexID {
            let name = extra.label ?? extra.account.key
            if let reading = extra.reading, reading.error == nil, !reading.windows.isEmpty {
                let fresh = reading.snapshot(account: extra.account)
                insertIfNew(fresh)
                states.append(AccountState(account: extra.account, name: name, snapshot: fresh, problem: nil))
            } else {
                let last = (try? store.latestSnapshot(account: extra.account)) ?? nil
                states.append(AccountState(
                    account: extra.account, name: name,
                    snapshot: last.map { LimitSnapshot(account: $0.account, takenAt: $0.takenAt, windows: $0.windows, stale: true) },
                    problem: last == nil ? "Noch keine Limits" : "Limits nicht aktuell"))
            }
        }
        return states
    }

    private static func claudeProblem(_ error: any Error) -> String {
        switch error as? ClaudeLimitsError {
        case .tokenExpired: "Login abgelaufen – Claude einmal starten"
        case .noCredentials: "Nicht angemeldet"
        case .keychainDenied: "Schlüsselbund-Zugriff verweigert – im Popup erneut versuchen"
        case .http(429): "Abfrage gedrosselt"
        default: "Abfrage fehlgeschlagen"
        }
    }
}

private extension Result where Failure == any Error {
    init(_ body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}
