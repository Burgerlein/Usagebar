import Testing
import Foundation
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
        if fail { throw ClaudeLimitsError.badResponse }
        return 0
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    var value: Int { lock.withLock { n } }
    func increment() { lock.withLock { n += 1 } }
}

private struct FakeClaude: ClaudeLimitsFetching {
    let results: [String: Result<LimitSnapshot, ClaudeLimitsError>]
    func fetch(_ account: ClaudeAccount, now: Date) async throws -> LimitSnapshot {
        try results[account.configDir]!.get()
    }
}

private struct FakeProvider: LimitProvider {
    let account: AccountID
    let name: String
    let result: Result<LimitSnapshot, any Error>
    func fetch(now: Date) async throws -> LimitSnapshot { try result.get() }
}

private struct Described: LocalizedError { var errorDescription: String? { "kaputt" } }

@MainActor private final class CapturingSink: RefreshSink {
    var updates: [[AccountState]] = []
    var totals: [Totals] = []
    func update(accounts: [AccountState], totals: Totals, at: Date) {
        updates.append(accounts); self.totals.append(totals)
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
                      claude: any ClaudeLimitsFetching, accounts: [ClaudeAccount],
                      extra: [any LimitProvider] = []) -> Refresher {
        Refresher(indexer: indexer, store: store,
                  aggregator: Aggregator(store: store, prices: (try? PriceTable.bundled()) ?? Self.prices, calendar: Calendar(identifier: .gregorian)),
                  claude: claude, accounts: accounts, extraProviders: extra, now: { Self.now })
    }

    @Test @MainActor func tokenExpiredKeepsLastSnapshotStaleWithProblem() async throws {
        let store = try Store(path: ":memory:")
        let old = snap(a.id, at: 5)
        try store.insert(old)
        let fresh = snap(b.id, at: 9, pct: 42)
        let claude = FakeClaude(results: ["/a": .failure(.tokenExpired), "/b": .success(fresh)])
        let r = make(store: store, claude: claude, accounts: [a, b])
        let sink = CapturingSink()
        await r.start(sink: sink, interval: .seconds(3600))
        await r.refreshNow()
        await r.stop()
        let states = try #require(sink.updates.last)
        #expect(states.map(\.account) == [a.id, b.id, AccountID(provider: .codex, key: "codex")])
        #expect(states[0].problem == "Login abgelaufen – Claude einmal starten")
        #expect(states[0].snapshot == LimitSnapshot(account: a.id, takenAt: old.takenAt, windows: old.windows, stale: true))
        #expect(states[1].problem == nil)
        #expect(states[1].snapshot == fresh)
        #expect(try store.latestSnapshot(account: b.id) == fresh)
        #expect(states[2].problem == "Noch keine Codex-Nutzung")
    }

    @Test func problemTextsPerError() async throws {
        let store = try Store(path: ":memory:")
        let c = ClaudeAccount(configDir: "/c", name: "C")
        let d = ClaudeAccount(configDir: "/d", name: "D")
        let claude = FakeClaude(results: ["/a": .failure(.noCredentials), "/b": .failure(.http(429)),
                                           "/c": .failure(.http(500)), "/d": .failure(.badResponse)])
        let r = make(store: store, claude: claude, accounts: [a, b, c, d])
        let states = await r.collectStates()
        #expect(states.prefix(4).map(\.problem) == ["Nicht angemeldet", "Abfrage gedrosselt",
                                                    "Abfrage fehlgeschlagen", "Abfrage fehlgeschlagen"])
        #expect(states[0].snapshot == nil)
    }

    @Test func codexStateComesFromStoreAndIsNotReinserted() async throws {
        let store = try Store(path: ":memory:")
        let codexID = AccountID(provider: .codex, key: "codex")
        let s = snap(codexID, at: 7)
        try store.insert(s)
        let r = make(store: store, claude: FakeClaude(results: [:]), accounts: [])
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
        let r = make(store: store, claude: FakeClaude(results: [:]), accounts: [], extra: [ok, bad])
        let states = await r.collectStates()
        #expect(states.map(\.name) == ["Codex", "Gemini", "Other"])
        #expect(states[1].problem == nil)
        #expect(try store.latestSnapshot(account: g) == snap(g, at: 3))
        #expect(states[2].problem == "kaputt")
    }

    @Test func indexerFailureDoesNotAbortCycle() async throws {
        let store = try Store(path: ":memory:")
        let fresh = snap(a.id, at: 9)
        let r = make(store: store, indexer: CountingIndexer(fail: true),
                     claude: FakeClaude(results: ["/a": .success(fresh)]), accounts: [a])
        let states = await r.collectStates()
        #expect(states[0].snapshot == fresh)
    }

    @Test @MainActor func stopWaitsForInFlightCycleAndSilencesSink() async throws {
        let store = try Store(path: ":memory:")
        let indexer = CountingIndexer()
        let r = make(store: store, indexer: indexer, claude: FakeClaude(results: [:]), accounts: [])
        let sink = CapturingSink()
        await r.start(sink: sink, interval: .seconds(3600))
        while indexer.runs == 0 { await Task.yield() }   // cycle is now running (100 ms)
        #expect(sink.updates.isEmpty)
        await r.stop()                                   // must not return before the cycle ended
        #expect(indexer.finished == 1)
        #expect(sink.updates.isEmpty)
    }

    @Test @MainActor func refreshNowAfterStopRunsNoCycle() async throws {
        let store = try Store(path: ":memory:")
        let indexer = CountingIndexer()
        let r = make(store: store, indexer: indexer, claude: FakeClaude(results: [:]), accounts: [])
        await r.stop()
        await r.refreshNow()
        #expect(indexer.runs == 0)
    }

    @Test @MainActor func startAfterStopRunsNoCycle() async throws {
        let store = try Store(path: ":memory:")
        let indexer = CountingIndexer()
        let r = make(store: store, indexer: indexer, claude: FakeClaude(results: [:]), accounts: [])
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
        let r = make(store: store, indexer: indexer, claude: FakeClaude(results: [:]), accounts: [])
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
