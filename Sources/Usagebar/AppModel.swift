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
    /// A manual refresh is running.
    private(set) var isRefreshing = false
    /// A refresher cycle (automatic or manual) is running.
    private(set) var isCycleRunning = false
    /// False until the first totals computed after a completed log index arrived (first launch: ~1 min).
    private(set) var totalsReady = false
    /// Set when the pipeline could not be built (e.g. the database is not writable).
    private(set) var setupProblem: String?
    /// Renames and manual config dirs; persisted in UserDefaults (live app only).
    private(set) var accountSettings = AccountSettings()
    /// Claude accounts as discovered on disk, before `accountSettings` are applied.
    private(set) var discoveredAccounts: [ClaudeAccount] = []
    private(set) var priceAsOf: String?

    /// Claude accounts as used by the pipeline and shown in the settings.
    var claudeAccounts: [ClaudeAccount] { accountSettings.applying(to: discoveredAccounts) }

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
    @ObservationIgnored private var persistsSettings = false
    /// Bumped on every reload; updates from refreshers of an older generation are dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var reloadTask: Task<Void, Never>?

    static let settingsKey = "accountSettings"
    static let customPricesURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Usagebar/prices.json")

    var isBusy: Bool { isRefreshing || isCycleRunning }

    /// Dollar text for a total; "–" while the first log index has not completed yet.
    func moneyText(_ usd: Double) -> String { totalsReady ? Formatting.money(usd) : "–" }

    var nextUpdate: Date? { lastUpdate.map { $0.addingTimeInterval(TimeInterval(Self.refreshInterval.components.seconds)) } }

    /// Live app: builds the pipeline and starts the 5-minute loop.
    init() {
        persistsSettings = true
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey),
           let saved = try? JSONDecoder().decode(AccountSettings.self, from: data) {
            accountSettings = saved
        }
        priceAsOf = try? PriceStore.load(customURL: Self.customPricesURL).asOf
        reloadPipeline()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.refresh(manual: false) }
        }
    }

    /// Fixed data, no refresher (no keychain, no logs).
    init(preview accounts: [AccountState], totals: Totals, at: Date, stats: [StatsRange: StatsSummary]) {
        previewStats = stats
        discoveredAccounts = accounts.filter { $0.account.provider == .claude }
            .map { ClaudeAccount(configDir: $0.account.key, name: $0.name) }
        priceAsOf = (try? PriceTable.bundled())?.asOf
        update(accounts: accounts, totals: totals, at: at, isIndexing: false)
    }

    /// Statistics for the stats view; `nil` when the store cannot be queried ("Keine Daten").
    /// The store query runs off the main actor (`.all` scans every event; the indexer may hold the database).
    func stats(_ range: StatsRange) async -> StatsSummary? {
        guard let aggregator else { return previewStats[range] }
        return await Task.detached(priority: .userInitiated) {
            try? aggregator.stats(range, now: Date())
        }.value
    }

    fileprivate func cycleStarted(generation: Int) {
        guard generation == self.generation else { return }
        cycleStarted()
    }

    fileprivate func update(accounts: [AccountState], totals: Totals, at: Date, isIndexing: Bool, generation: Int) {
        guard generation == self.generation else { return }
        update(accounts: accounts, totals: totals, at: at, isIndexing: isIndexing)
    }

    func cycleStarted() { isCycleRunning = true }

    func update(accounts: [AccountState], totals: Totals, at: Date, isIndexing: Bool) {
        self.accounts = accounts
        self.totals = totals
        self.lastUpdate = at
        if !isIndexing {
            totalsReady = true
            isCycleRunning = false
        }
    }

    /// `manual` (refresh button): also asks the keychain again for accounts whose access was denied.
    func refresh(manual: Bool = true) async {
        guard let refresher, !isRefreshing else { return }
        isRefreshing = true
        await refresher.refreshNow(manual: manual)
        isRefreshing = false
    }

    /// Stops the running pipeline (waiting for its in-flight cycle) and then builds a new one from the
    /// current settings and price table. One task, so old and new never overlap on the database.
    func reloadPipeline() {
        guard persistsSettings else { return }
        generation += 1
        let generation = generation
        setupProblem = nil
        isCycleRunning = false  // the old refresher's cycle can no longer report its end
        let previous = reloadTask
        previous?.cancel()
        reloadTask = Task { [weak self] in
            // Chained: the previous reload (and its stop) must be finished before this one touches the database.
            await previous?.value
            guard let self else { return }
            let old = self.refresher
            self.refresher = nil
            self.aggregator = nil
            if let old { await old.stop() }
            guard !Task.isCancelled, self.generation == generation else { return }
            do {
                // ZeroSub (Paseo plugin) labels are the default names; renames in the settings still win.
                let zeroSub = ZeroSubUsageReader().read()
                let discovered = zeroSub.labeling(
                    ClaudeAccounts.discover(home: FileManager.default.homeDirectoryForCurrentUser))
                self.discoveredAccounts = discovered
                let (refresher, aggregator) = try Self.makePipeline(
                    calendar: self.calendar, accounts: self.accountSettings.applying(to: discovered), zeroSub: zeroSub)
                self.refresher = refresher
                self.aggregator = aggregator
                await refresher.start(sink: GenerationSink(model: self, generation: generation),
                                      interval: Self.refreshInterval)
            } catch {
                self.setupProblem = "Start fehlgeschlagen: \(error.localizedDescription)"
            }
        }
    }

    /// Renames only relabel: no pipeline rebuild (a rebuild would hit the usage endpoint again).
    func rename(configDir: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { accountSettings.renames[configDir] = nil } else { accountSettings.renames[configDir] = trimmed }
        persistSettings()
        let claude = claudeAccounts
        let names = Dictionary(uniqueKeysWithValues: claude.map { ($0.id, $0.name) })
        accounts = accounts.map { state in
            guard let n = names[state.account] else { return state }
            return AccountState(account: state.account, name: n, snapshot: state.snapshot, problem: state.problem)
        }
        if let refresher { Task { await refresher.setAccounts(claude) } }
    }

    func addManualConfigDir(_ dir: String) {
        guard !claudeAccounts.contains(where: { $0.configDir == dir }) else { return }
        accountSettings.manualConfigDirs.append(dir)
        persistSettings()
        reloadPipeline()
    }

    func removeManualConfigDir(_ dir: String) {
        accountSettings.manualConfigDirs.removeAll { $0 == dir }
        accountSettings.renames[dir] = nil
        persistSettings()
        reloadPipeline()
    }

    /// Validates and stores a price table; throws (leaving the current one) on invalid JSON.
    func importPrices(from url: URL) throws {
        if persistsSettings {
            priceAsOf = try PriceStore.importFile(url, to: Self.customPricesURL).asOf
        } else {
            priceAsOf = try PriceTable(json: Data(contentsOf: url)).asOf
        }
        reloadPipeline()
    }

    private func persistSettings() {
        guard persistsSettings else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(accountSettings), forKey: Self.settingsKey)
    }

    private static func makePipeline(calendar: Calendar, accounts: [ClaudeAccount],
                                     zeroSub: ZeroSubData) throws -> (Refresher, Aggregator) {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let supportDir = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
            .appendingPathComponent("Usagebar", isDirectory: true)
        try fm.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let store = try Store(path: supportDir.appendingPathComponent("usagebar.sqlite").path)

        var sources = [LogSource(root: home.appendingPathComponent(".claude/projects"), kind: .claude)]
        sources += accounts.map {
            LogSource(root: URL(fileURLWithPath: $0.configDir).appendingPathComponent("projects"), kind: .claude)
        }
        sources.append(LogSource(root: home.appendingPathComponent(".codex/sessions"), kind: .codex))
        // Further Codex logins managed by ZeroSub: their dollars count as Codex, their limits come from ZeroSub.
        for account in zeroSub.accounts where account.account.provider == .codex {
            guard let accountHome = account.home else { continue }
            let sessions = URL(fileURLWithPath: accountHome).appendingPathComponent("sessions")
            if fm.fileExists(atPath: sessions.path) {
                sources.append(LogSource(root: sessions, kind: .codex, readsLimits: false))
            }
        }

        let aggregator = Aggregator(store: store, prices: try PriceStore.load(customURL: customPricesURL), calendar: calendar)
        let refresher = Refresher(
            indexer: LogIndexer(store: store, sources: sources),
            store: store,
            aggregator: aggregator,
            claude: ClaudeLimitsClient(credentials: KeychainCredentialReader(), home: home),
            accounts: accounts,
            extraProviders: [AntigravityProvider()],
            zeroSub: { ZeroSubUsageReader().read() }
        )
        return (refresher, aggregator)
    }
}

/// Forwards refresher updates to the model only while its generation is current.
@MainActor private final class GenerationSink: RefreshSink {
    private weak var model: AppModel?
    private let generation: Int
    init(model: AppModel, generation: Int) { self.model = model; self.generation = generation }
    func cycleStarted() { model?.cycleStarted(generation: generation) }
    func update(accounts: [AccountState], totals: Totals, at: Date, isIndexing: Bool) {
        model?.update(accounts: accounts, totals: totals, at: at, isIndexing: isIndexing, generation: generation)
    }
}
