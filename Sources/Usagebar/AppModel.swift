import AppKit
import Observation
import UsagebarCore

/// Owns the refresh pipeline and the state the popover renders.
@MainActor @Observable
final class AppModel: RefreshSink {
    static let refreshInterval: Duration = .seconds(300)

    private(set) var accounts: [AccountState] = []
    private(set) var totals = Totals(today: Money(), week: Money(), byProviderToday: [:])
    private(set) var lastUpdate: Date?
    private(set) var isRefreshing = false
    /// Set when the pipeline could not be built (e.g. the database is not writable).
    private(set) var setupProblem: String?

    let calendar: Calendar = {
        var c = Calendar.current
        c.firstWeekday = 2
        return c
    }()

    @ObservationIgnored private var refresher: Refresher?
    @ObservationIgnored private var aggregator: Aggregator?
    /// `--preview`: fixed statistics instead of store queries.
    @ObservationIgnored private var previewStats: [StatsRange: StatsSummary] = [:]
    @ObservationIgnored private var wakeObserver: (any NSObjectProtocol)?

    var nextUpdate: Date? { lastUpdate.map { $0.addingTimeInterval(TimeInterval(Self.refreshInterval.components.seconds)) } }

    /// Live app: builds the pipeline and starts the 5-minute loop.
    init() {
        do {
            (refresher, aggregator) = try Self.makePipeline(calendar: calendar)
        } catch {
            setupProblem = "Start fehlgeschlagen: \(error.localizedDescription)"
        }
        guard let refresher else { return }
        Task { await refresher.start(sink: self, interval: Self.refreshInterval) }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
    }

    /// Fixed data, no refresher (no keychain, no logs).
    init(preview accounts: [AccountState], totals: Totals, at: Date, stats: [StatsRange: StatsSummary]) {
        previewStats = stats
        update(accounts: accounts, totals: totals, at: at)
    }

    /// Statistics for the stats view; `nil` when the store cannot be queried ("Keine Daten").
    /// The store query runs off the main actor (`.all` scans every event; the indexer may hold the database).
    func stats(_ range: StatsRange) async -> StatsSummary? {
        guard let aggregator else { return previewStats[range] }
        return await Task.detached(priority: .userInitiated) {
            try? aggregator.stats(range, now: Date())
        }.value
    }

    func update(accounts: [AccountState], totals: Totals, at: Date) {
        self.accounts = accounts
        self.totals = totals
        self.lastUpdate = at
    }

    func refresh() async {
        guard let refresher, !isRefreshing else { return }
        isRefreshing = true
        await refresher.refreshNow()
        isRefreshing = false
    }

    private static func makePipeline(calendar: Calendar) throws -> (Refresher, Aggregator) {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let supportDir = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
            .appendingPathComponent("Usagebar", isDirectory: true)
        try fm.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let store = try Store(path: supportDir.appendingPathComponent("usagebar.sqlite").path)

        let accounts = ClaudeAccounts.discover(home: home)
        var sources = [LogSource(root: home.appendingPathComponent(".claude/projects"), kind: .claude)]
        sources += accounts.map {
            LogSource(root: URL(fileURLWithPath: $0.configDir).appendingPathComponent("projects"), kind: .claude)
        }
        sources.append(LogSource(root: home.appendingPathComponent(".codex/sessions"), kind: .codex))

        let aggregator = Aggregator(store: store, prices: try PriceTable.bundled(), calendar: calendar)
        let refresher = Refresher(
            indexer: LogIndexer(store: store, sources: sources),
            store: store,
            aggregator: aggregator,
            claude: ClaudeLimitsClient(credentials: KeychainCredentialReader(), home: home),
            accounts: accounts,
            extraProviders: []
        )
        return (refresher, aggregator)
    }
}
