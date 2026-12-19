import Testing
import Foundation
import SQLite3
@testable import UsagebarCore

private final class CountingIndexer: LogIndexing {
    private let counter = Counter()
    private let done = Counter()
    let fail: Bool
    init(fail: Bool = false) { self.fail = fail }
    var runs: Int { counter.value }
    var finished: Int { done.value }
    func run() async throws -> Int {
        counter.increment()
        try await Task.sleep(for: .milliseconds(100))
        done.increment()
        if fail { throw Described() }
        return 0
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    var value: Int { lock.withLock { n } }
    func increment() { lock.withLock { n += 1 } }
}

/// Claude Code cache per config dir; counts reads.
private final class FakeCache: ClaudeCachedUsageReading, @unchecked Sendable {
    private let lock = NSLock()
    private let usage: [String: ClaudeCachedUsage]
    private var count = 0
    init(_ usage: [String: ClaudeCachedUsage] = [:]) { self.usage = usage }
    var reads: Int { lock.withLock { count } }
    func read(_ account: ClaudeAccount) -> ClaudeCachedUsage? {
        lock.withLock { count += 1 }
        return usage[account.configDir]
    }
}

private struct FakeProvider: LimitProvider {
    let account: AccountID
    let name: String
    let result: Result<LimitSnapshot, any Error>
    func fetch(now: Date, manual: Bool) async throws -> LimitSnapshot { try result.get() }
}

/// Records the `manual` flag of each fetch; takes `delay` to answer.
private final class SlowProvider: LimitProvider, @unchecked Sendable {
    let account = AccountID(provider: .gemini, key: "antigravity")
    let name = "Gemini"
    let delay: Duration
    private let lock = NSLock()
    private var flags: [Bool] = []
    init(delay: Duration) { self.delay = delay }
    var manualFlags: [Bool] { lock.withLock { flags } }
    func fetch(now: Date, manual: Bool) async throws -> LimitSnapshot {
        lock.withLock { flags.append(manual) }
        try await Task.sleep(for: delay)
        return LimitSnapshot(account: account, takenAt: now,
                             windows: [LimitWindow(name: "Gemini 5h", minutes: 300, usedPercent: 5, resetsAt: nil)],
                             stale: false)
    }
}

private struct Described: LocalizedError { var errorDescription: String? { "kaputt" } }

/// Inserts one priced event into the store while "indexing".
private struct InsertingIndexer: LogIndexing {
    let store: Store
    let event: UsageEvent
    func run() async throws -> Int { try store.insert([event]) }
}

@MainActor private final class CapturingSink: RefreshSink {
    var updates: [[AccountState]] = []
    var totals: [Totals] = []
    var indexingFlags: [Bool] = []
    var cyclesStarted = 0
    /// Number of updates already received when each cycle started.
    var updatesAtCycleStart: [Int] = []
    func cycleStarted() {
        cyclesStarted += 1
        updatesAtCycleStart.append(updates.count)
    }
    func update(accounts: [AccountState], totals: Totals, at: Date, isIndexing: Bool) {
        updates.append(accounts); self.totals.append(totals); indexingFlags.append(isIndexing)
    }
}

struct RefresherTests {
    static let now = Date(timeIntervalSince1970: 1_000_000)
    static let prices = try! PriceTable(json: Data("""
    {"models":{}}
    """.utf8))

    let a = ClaudeAccount(configDir: "/a", name: "A")
    let b = ClaudeAccount(configDir: "/b", name: "B")

    private func snap(_ id: AccountID, at t: TimeInterval = 1, stale: Bool = false, pct: Double = 10) -> LimitSnapshot {
        LimitSnapshot(account: id, takenAt: Date(timeIntervalSince1970: t),
                      windows: [LimitWindow(name: "5h", minutes: 300, usedPercent: pct, resetsAt: nil)], stale: stale)
    }

    private func make(store: Store, indexer: any LogIndexing = CountingIndexer(),
                      cache: any ClaudeCachedUsageReading = FakeCache(), accounts: [ClaudeAccount],
                      extra: [any LimitProvider] = [], zeroSub: ZeroSubData = ZeroSubData()) -> Refresher {
        Refresher(indexer: indexer, store: store,
                  aggregator: Aggregator(store: store, prices: (try? PriceTable.bundled()) ?? Self.prices, calendar: Calendar(identifier: .gregorian)),
                  claudeCache: cache, accounts: accounts, extraProviders: extra, zeroSub: { zeroSub },
                  now: { Self.now }, calendar: Self.utc)
    }

    /// `now` is 1970-01-12 13:46:40 in this calendar.
    static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func cached(age: TimeInterval, pct: Double = 44) -> ClaudeCachedUsage {
        ClaudeCachedUsage(fetchedAt: Self.now.addingTimeInterval(-age),
                          windows: [LimitWindow(name: "5h", minutes: 300, usedPercent: pct, resetsAt: nil)])
    }

    private func zs(_ account: AccountID, label: String = "ZS", managed: Bool = false, home: String? = nil,
                    age: TimeInterval?, error: String? = nil, pct: Double = 33) -> ZeroSubAccount {
        let reading = age.map {
            ZeroSubReading(fetchedAt: Self.now.addingTimeInterval(-$0), error: error,
                           windows: [LimitWindow(name: "5h", minutes: 300, usedPercent: pct, resetsAt: nil)])
        }
        return ZeroSubAccount(account: account, label: label, home: home, managed: managed, reading: reading)
    }

    // MARK: Claude limits (ZeroSub, Claude Code cache)

    @Test func freshZeroSubReadingIsUsedAndStored() async throws {
        let store = try Store(path: ":memory:")
        let data = ZeroSubData(accounts: [zs(a.id, age: 120)])
        let states = await make(store: store, accounts: [a], zeroSub: data).collectStates()
        let expected = LimitSnapshot(account: a.id, takenAt: Self.now.addingTimeInterval(-120),
                                     windows: [LimitWindow(name: "5h", minutes: 300, usedPercent: 33, resetsAt: nil)],
                                     stale: false)
        #expect(states[0].snapshot == expected)
        #expect(states[0].problem == nil)
        #expect(states[0].name == "A")
        #expect(try store.latestSnapshot(account: a.id) == expected)
    }

    @Test func oldZeroSubReadingIsUsedButMarkedStale() async throws {
        let store = try Store(path: ":memory:")
        let data = ZeroSubData(accounts: [zs(a.id, age: 30 * 60)])
        let states = await make(store: store, accounts: [a], zeroSub: data).collectStates()
        #expect(states[0].snapshot?.stale == true)
        #expect(states[0].snapshot?.windows.first?.usedPercent == 33)
        #expect(states[0].problem == "Stand von 13:16")
        // Stored as the (correct at its time) reading, not as stale.
        #expect(try store.latestSnapshot(account: a.id)?.stale == false)
    }

    @Test func readingFromAnotherDayShowsDate() async throws {
        let store = try Store(path: ":memory:")
        let cache = FakeCache(["/a": cached(age: 2 * 86_400)])
        let states = await make(store: store, cache: cache, accounts: [a]).collectStates()
        #expect(states[0].snapshot?.stale == true)
        #expect(states[0].problem == "Stand vom 10.01. 13:46")
    }

    @Test func claudeCodeCacheIsUsedWithoutZeroSubOrWhenZeroSubFailed() async throws {
        let store = try Store(path: ":memory:")
        let cache = FakeCache(["/a": cached(age: 60, pct: 11), "/b": cached(age: 60, pct: 22)])
        let data = ZeroSubData(accounts: [zs(b.id, age: 30, error: "HTTP 429")])
        let states = await make(store: store, cache: cache, accounts: [a, b], zeroSub: data).collectStates()
        #expect(states.prefix(2).map { $0.snapshot?.windows.first?.usedPercent } == [11, 22])
        #expect(states.prefix(2).map(\.problem) == [nil, nil])
        #expect(states[0].snapshot?.takenAt == Self.now.addingTimeInterval(-60))
        #expect(states[0].snapshot?.stale == false)
    }

    @Test func newerOfZeroSubAndClaudeCodeCacheWins() async throws {
        let store = try Store(path: ":memory:")
        let cache = FakeCache(["/a": cached(age: 60, pct: 11), "/b": cached(age: 3600, pct: 22)])
        let data = ZeroSubData(accounts: [zs(a.id, age: 600, pct: 1), zs(b.id, age: 120, pct: 2)])
        let states = await make(store: store, cache: cache, accounts: [a, b], zeroSub: data).collectStates()
        #expect(states.prefix(2).map { $0.snapshot?.windows.first?.usedPercent } == [11, 2])
    }

    @Test func noLimitDataKeepsLastSnapshotStale() async throws {
        let store = try Store(path: ":memory:")
        let old = snap(a.id, at: 5)
        try store.insert(old)
        let states = await make(store: store, accounts: [a, b]).collectStates()
        let problem = "Keine Limit-Daten – Claude einmal nutzen oder Paseo starten"
        #expect(states.prefix(2).map(\.problem) == [problem, problem])
        #expect(states[0].snapshot == LimitSnapshot(account: a.id, takenAt: old.takenAt, windows: old.windows, stale: true))
        #expect(states[1].snapshot == nil)
    }

    @Test func unchangedReadingsAreStoredOnce() async throws {
        let store = try Store(path: ":memory:")
        let data = ZeroSubData(accounts: [zs(a.id, age: 60)])
        let cache = FakeCache(["/b": cached(age: 3600)])
        let r = make(store: store, cache: cache, accounts: [a, b], zeroSub: data)
        await r.refreshNow()
        await r.refreshNow()
        #expect(try store.snapshots(account: a.id, from: .distantPast, to: .distantFuture).count == 1)
        #expect(try store.snapshots(account: b.id, from: .distantPast, to: .distantFuture).count == 1)
        #expect(cache.reads == 4)
    }

    @Test func readingOlderThanStoredSnapshotIsNotStoredAgain() async throws {
        let store = try Store(path: ":memory:")
        try store.insert(snap(a.id, at: Self.now.timeIntervalSince1970 - 60))
        let r = make(store: store, cache: FakeCache(["/a": cached(age: 3600)]), accounts: [a])
        await r.refreshNow()
        await r.refreshNow()
        #expect(try store.snapshots(account: a.id, from: .distantPast, to: .distantFuture).count == 1)
    }

    @Test func codexPrefersNewerZeroSubReadingAndUsesLabel() async throws {
        let store = try Store(path: ":memory:")
        let codexID = AccountID(provider: .codex, key: "codex")
        let log = snap(codexID, at: Self.now.timeIntervalSince1970 - 600)
        try store.insert(log)
        let newer = ZeroSubData(accounts: [zs(codexID, label: "Privat - Codex", age: 60, pct: 70)])
        var states = await make(store: store, accounts: [], zeroSub: newer).collectStates()
        #expect(states.map(\.name) == ["Privat - Codex"])
        #expect(states[0].snapshot?.windows.first?.usedPercent == 70)
        #expect(states[0].snapshot?.takenAt == Self.now.addingTimeInterval(-60))

        let older = ZeroSubData(accounts: [zs(codexID, age: 3600, pct: 1)])
        let store2 = try Store(path: ":memory:")
        try store2.insert(log)
        states = await make(store: store2, accounts: [], zeroSub: older).collectStates()
        #expect(states[0].snapshot == log)

        let failed = ZeroSubData(accounts: [zs(codexID, age: 1, error: "boom", pct: 1)])
        let store3 = try Store(path: ":memory:")
        try store3.insert(log)
        states = await make(store: store3, accounts: [], zeroSub: failed).collectStates()
        #expect(states[0].snapshot == log)
    }

    @Test func managedCodexAccountsBecomeExtraTiles() async throws {
        let store = try Store(path: ":memory:")
        let codexID = AccountID(provider: .codex, key: "codex")
        let managed = AccountID(provider: .codex, key: "codex-9276")
        let silent = AccountID(provider: .codex, key: "codex-0000")
        let data = ZeroSubData(accounts: [
            zs(managed, label: "me@example.com", managed: true, age: 30, pct: 12),
            zs(codexID, label: "Privat - Codex", age: 30),
            zs(silent, label: "leer", managed: true, age: nil),
        ])
        let g = AccountID(provider: .gemini, key: "antigravity")
        let gemini = FakeProvider(account: g, name: "Gemini", result: .success(snap(g, at: 3)))
        let states = await make(store: store, cache: FakeCache(["/a": cached(age: 60)]),
                                accounts: [a], extra: [gemini], zeroSub: data).collectStates()
        #expect(states.map(\.account) == [a.id, codexID, managed, silent, g])
        #expect(states[2].name == "me@example.com")
        #expect(states[2].snapshot?.windows.first?.usedPercent == 12)
        #expect(states[2].problem == nil)
        #expect(try store.latestSnapshot(account: managed)?.windows.first?.usedPercent == 12)
        #expect(states[3].snapshot == nil)
        #expect(states[3].problem == "Noch keine Limits")
    }

    @Test func codexStateComesFromStoreAndIsNotReinserted() async throws {
        let store = try Store(path: ":memory:")
        let codexID = AccountID(provider: .codex, key: "codex")
        let s = snap(codexID, at: 7)
        try store.insert(s)
        let r = make(store: store, accounts: [])
        let states = await r.collectStates()
        #expect(states.count == 1)
        #expect(states[0].name == "Codex")
        #expect(states[0].snapshot == s)
        #expect(states[0].problem == nil)
        #expect(try store.snapshots(account: codexID, from: .distantPast, to: .distantFuture).count == 1)
    }

    @Test func extraProviderSuccessAndFailure() async throws {
        let store = try Store(path: ":memory:")
        let g = AccountID(provider: .gemini, key: "antigravity")
        let ok = FakeProvider(account: g, name: "Gemini", result: .success(snap(g, at: 3)))
        let g2 = AccountID(provider: .gemini, key: "other")
        let bad = FakeProvider(account: g2, name: "Other", result: .failure(Described()))
        let r = make(store: store, accounts: [], extra: [ok, bad])
        let states = await r.collectStates()
        #expect(states.map(\.name) == ["Codex", "Gemini", "Other"])
        #expect(states[1].problem == nil)
        #expect(try store.latestSnapshot(account: g) == snap(g, at: 3))
        #expect(states[2].problem == "kaputt")
    }

    @Test @MainActor func slowExtraProviderDoesNotDelayFirstPush() async throws {
        let store = try Store(path: ":memory:")
        let slow = SlowProvider(delay: .milliseconds(300))
        let r = make(store: store, accounts: [], extra: [slow])
        let sink = CapturingSink()
        await r.start(sink: sink, interval: .seconds(3600))
        while sink.indexingFlags.count < 2 { await Task.yield() }   // the loop's first cycle is done…
        try await Task.sleep(for: .milliseconds(100))               // …and no longer in flight (else it is joined)
        await r.refreshNow(manual: true)
        await r.stop()
        #expect(slow.manualFlags == [false, true])
        // First push of the first cycle: placeholder (no snapshot yet), then the fetched snapshot.
        #expect(sink.updates[0].map(\.account.provider) == [.codex, .gemini])
        #expect(sink.updates[0][1].snapshot == nil)
        #expect(sink.updates[0][1].problem == nil)
        #expect(sink.updates[1][1].snapshot?.windows.first?.usedPercent == 5)
        // Later cycles start with the previous result.
        #expect(sink.updates[2][1].snapshot?.windows.first?.usedPercent == 5)
    }

    @Test func indexerFailureDoesNotAbortCycle() async throws {
        let store = try Store(path: ":memory:")
        let fresh = LimitSnapshot(account: a.id, takenAt: cached(age: 60).fetchedAt, windows: cached(age: 60).windows, stale: false)
        let r = make(store: store, indexer: CountingIndexer(fail: true),
                     cache: FakeCache(["/a": cached(age: 60)]), accounts: [a])
        let states = await r.collectStates()
        #expect(states[0].snapshot == fresh)
    }

    @Test @MainActor func stopWaitsForInFlightCycleAndSilencesSink() async throws {
        let store = try Store(path: ":memory:")
        let indexer = CountingIndexer()
        let r = make(store: store, indexer: indexer, accounts: [])
        let sink = CapturingSink()
        await r.start(sink: sink, interval: .seconds(3600))
        while indexer.runs == 0 { await Task.yield() }   // cycle is now indexing (100 ms)
        #expect(sink.indexingFlags == [true])            // limits were pushed before indexing
        await r.stop()                                   // must not return before the cycle ended
        #expect(indexer.finished == 1)
        #expect(sink.indexingFlags == [true])            // no post-index update after stop
    }

    @Test @MainActor func limitsArePushedBeforeIndexingThenTotalsAfter() async throws {
        let store = try Store(path: ":memory:")
        let fresh = LimitSnapshot(account: a.id, takenAt: cached(age: 60).fetchedAt, windows: cached(age: 60).windows, stale: false)
        let event = UsageEvent(id: "e", provider: .claude, model: "claude-opus-5-5",
                               timestamp: Self.now.addingTimeInterval(-60),
                               tokens: TokenUsage(input: 1_000_000, output: 0, cacheWrite: 0, cacheRead: 0))
        let r = make(store: store, indexer: InsertingIndexer(store: store, event: event),
                     cache: FakeCache(["/a": cached(age: 60)]), accounts: [a])
        let sink = CapturingSink()
        await r.start(sink: sink, interval: .seconds(3600))
        await r.refreshNow()
        await r.stop()
        #expect(sink.cyclesStarted == 1)
        #expect(sink.updatesAtCycleStart == [0])
        #expect(sink.indexingFlags == [true, false])
        #expect(sink.updates.map { $0.first?.snapshot } == [fresh, fresh])
        #expect(sink.totals.map(\.today.usd) == [0, 4])
    }

    @Test @MainActor func totalsErrorKeepsPreviousTotals() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("usagebar-refresher-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("db.sqlite").path
        let store = try Store(path: path)
        try store.insert([UsageEvent(id: "e", provider: .claude, model: "claude-opus-5-5",
                                     timestamp: Self.now.addingTimeInterval(-60),
                                     tokens: TokenUsage(input: 1_000_000, output: 0, cacheWrite: 0, cacheRead: 0))])
        let r = make(store: store, indexer: CountingIndexer(), accounts: [])
        let sink = CapturingSink()
        await r.start(sink: sink, interval: .seconds(3600))
        await r.refreshNow()
        // Break the store behind the refresher's back: totals queries now throw.
        var raw: OpaquePointer?
        #expect(sqlite3_open(path, &raw) == SQLITE_OK)
        #expect(sqlite3_exec(raw, "DROP TABLE usage_event", nil, nil, nil) == SQLITE_OK)
        sqlite3_close(raw)
        await r.refreshNow()
        await r.stop()
        #expect(sink.totals.count == 4)
        #expect(sink.totals.map(\.today.usd) == [4, 4, 4, 4])
    }

    @Test @MainActor func refreshNowAfterStopRunsNoCycle() async throws {
        let store = try Store(path: ":memory:")
        let indexer = CountingIndexer()
        let r = make(store: store, indexer: indexer, accounts: [])
        await r.stop()
        await r.refreshNow()
        #expect(indexer.runs == 0)
    }

    @Test @MainActor func startAfterStopRunsNoCycle() async throws {
        let store = try Store(path: ":memory:")
        let indexer = CountingIndexer()
        let r = make(store: store, indexer: indexer, accounts: [])
        let sink = CapturingSink()
        await r.stop()
        await r.start(sink: sink, interval: .seconds(3600))
        try await Task.sleep(for: .milliseconds(200))
        #expect(indexer.runs == 0)
        #expect(sink.updates.isEmpty)
    }

    @Test func concurrentRefreshesRunIndexerOnce() async throws {
        let store = try Store(path: ":memory:")
        let indexer = CountingIndexer()
        let r = make(store: store, indexer: indexer, accounts: [])
        async let x: Void = r.refreshNow()
        async let y: Void = r.refreshNow()
        _ = await (x, y)
        #expect(indexer.runs == 1)
        await r.refreshNow()
        #expect(indexer.runs == 2)
    }
}

extension Refresher {
    /// Runs one cycle and returns what the sink received.
    fileprivate func collectStates() async -> [AccountState] {
        let sink = CapturingSink()
        start(sink: sink, interval: .seconds(3600))
        await refreshNow()
        await stop()
        return await sink.updates.last ?? []
    }
}
