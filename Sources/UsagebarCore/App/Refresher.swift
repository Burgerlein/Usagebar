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

/// Runs one refresh cycle (fetch limits → store snapshots → push → index logs → push again),
/// every `interval` and on demand. Limits are pushed before indexing so a long first index (~1 min)
/// does not leave the popover empty. Concurrent `refreshNow()` calls share one in-flight cycle.
public actor Refresher {
    private let indexer: any LogIndexing
    private let store: Store
    private let aggregator: Aggregator
    private let claudeCache: any ClaudeCachedUsageReading
    private var accounts: [ClaudeAccount]
    private let extraProviders: [any LimitProvider]
    private let zeroSub: @Sendable () -> ZeroSubData
    private let now: @Sendable () -> Date
    private let calendar: Calendar

    private var sink: RefreshSink?
    private var inFlight: Task<Void, Never>?
    private var loop: Task<Void, Never>?
    /// Terminal: once stopped, a refresher neither starts nor runs cycles again.
    private var stopped = false
    /// Last successfully computed totals; reused when a totals query fails.
    private var lastTotals: Totals?
    private var lastExtraStates: [AccountState]?

    private static let codexID = AccountID(provider: .codex, key: "codex")
    /// A Claude limit reading older than this is shown as stale ("Stand von …").
    static let claudeMaxAge: TimeInterval = 15 * 60

    public init(indexer: any LogIndexing, store: Store, aggregator: Aggregator,
                claudeCache: any ClaudeCachedUsageReading, accounts: [ClaudeAccount],
                extraProviders: [any LimitProvider],
                zeroSub: @escaping @Sendable () -> ZeroSubData = { ZeroSubData() },
                now: @escaping @Sendable () -> Date = Date.init,
                calendar: Calendar = .current) {
        self.indexer = indexer; self.store = store; self.aggregator = aggregator
        self.claudeCache = claudeCache; self.accounts = accounts; self.extraProviders = extraProviders
        self.zeroSub = zeroSub
        self.now = now
        self.calendar = calendar
    }

    /// `manual`: user-triggered; self-throttling providers fetch anyway. A request that arrives while a cycle
    /// runs joins that cycle.
    public func refreshNow(manual: Bool = false) async {
        if stopped { return }
        if let running = inFlight {
            await running.value
            return
        }
        let task = Task { await self.runCycle(manual: manual) }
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

    private func runCycle(manual: Bool) async {
        if let sink { await sink.cycleStarted() }
        let taken = now()
        let zs = zeroSub()
        let claudeStates = claudeStates(taken, zeroSub: zs)
        // Extra providers can be slow (agy takes ~10 s): they run alongside the index and the first push shows
        // their previous state.
        await push(claudeStates + codexStates(zs) + pendingExtraStates(), at: taken, isIndexing: true)
        async let extras = fetchExtra(taken, manual: manual)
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

    /// Per account the newer of its error-free ZeroSub reading and Claude Code's own cached usage
    /// (`.claude.json`); local files only. Readings older than `claudeMaxAge` are shown stale.
    private func claudeStates(_ at: Date, zeroSub: ZeroSubData) -> [AccountState] {
        accounts.map { account in
            var candidates: [(fetchedAt: Date, windows: [LimitWindow])] = []
            if let reading = zeroSub.account(for: account.id)?.reading, reading.error == nil, !reading.windows.isEmpty {
                candidates.append((reading.fetchedAt, reading.windows))
            }
            if let cached = claudeCache.read(account), !cached.windows.isEmpty {
                candidates.append((cached.fetchedAt, cached.windows))
            }
            // `max(by:)` keeps the first of equal maxima: on a tie ZeroSub wins.
            guard let best = candidates.max(by: { $0.fetchedAt < $1.fetchedAt }) else {
                let last = (try? store.latestSnapshot(account: account.id)) ?? nil
                return AccountState(
                    account: account.id, name: account.name,
                    snapshot: last.map { LimitSnapshot(account: $0.account, takenAt: $0.takenAt, windows: $0.windows, stale: true) },
                    problem: "Keine Limit-Daten – Claude einmal nutzen oder Paseo starten")
            }
            let snapshot = LimitSnapshot(account: account.id, takenAt: best.fetchedAt, windows: best.windows, stale: false)
            insertIfNew(snapshot)
            guard at.timeIntervalSince(best.fetchedAt) > Self.claudeMaxAge else {
                return AccountState(account: account.id, name: account.name, snapshot: snapshot, problem: nil)
            }
            return AccountState(
                account: account.id, name: account.name,
                snapshot: LimitSnapshot(account: account.id, takenAt: best.fetchedAt, windows: best.windows, stale: true),
                problem: asOfText(best.fetchedAt, now: at))
        }
    }

    /// "Stand von 13:05" for today, else "Stand vom 17.12. 13:05".
    private func asOfText(_ date: Date, now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        if calendar.isDate(date, inSameDayAs: now) {
            f.dateFormat = "HH:mm"
            return "Stand von \(f.string(from: date))"
        }
        f.dateFormat = "dd.MM. HH:mm"
        return "Stand vom \(f.string(from: date))"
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

    /// ZeroSub and Claude Code readings repeat across cycles; store each one once, and only if it is newer than
    /// what is stored (an older reading would otherwise be re-inserted every cycle).
    private func insertIfNew(_ snapshot: LimitSnapshot) {
        let last = (try? store.latestSnapshot(account: snapshot.account)) ?? nil
        if last.map({ snapshot.takenAt > $0.takenAt }) ?? true { try? store.insert(snapshot) }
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
}

private extension Result where Failure == any Error {
    init(_ body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}
