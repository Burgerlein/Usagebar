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

    static let settingsKey = "accountSettings"
    static let customPricesURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Usagebar/prices.json")

    var nextUpdate: Date? { lastUpdate.map { $0.addingTimeInterval(TimeInterval(Self.refreshInterval.components.seconds)) } }

    /// Live app: builds the pipeline and starts the 5-minute loop.
    init() {
        persistsSettings = true
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey),
           let saved = try? JSONDecoder().decode(AccountSettings.self, from: data) {
            accountSettings = saved
        }
        priceAsOf = PriceStore.load(customURL: Self.customPricesURL).asOf
        reloadPipeline()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
    }

    /// Fixed data, no refresher (no keychain, no logs).
    init(preview accounts: [AccountState], totals: Totals, at: Date, stats: [StatsRange: StatsSummary]) {
        previewStats = stats
        discoveredAccounts = accounts.filter { $0.account.provider == .claude }
            .map { ClaudeAccount(configDir: $0.account.key, name: $0.name) }
        priceAsOf = (try? PriceTable.bundled())?.asOf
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

    /// Stops the running pipeline and builds a new one from the current settings and price table.
    func reloadPipeline() {
        guard persistsSettings else { return }
        if let old = refresher { Task { await old.stop() } }
        refresher = nil
        aggregator = nil
        setupProblem = nil
        do {
            let discovered = ClaudeAccounts.discover(home: FileManager.default.homeDirectoryForCurrentUser)
            discoveredAccounts = discovered
            (refresher, aggregator) = try Self.makePipeline(
                calendar: calendar, accounts: accountSettings.applying(to: discovered))
        } catch {
            setupProblem = "Start fehlgeschlagen: \(error.localizedDescription)"
        }
        guard let refresher else { return }
        Task { await refresher.start(sink: self, interval: Self.refreshInterval) }
    }

    func rename(configDir: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { accountSettings.renames[configDir] = nil } else { accountSettings.renames[configDir] = trimmed }
        settingsChanged()
    }

    func addManualConfigDir(_ dir: String) {
        guard !claudeAccounts.contains(where: { $0.configDir == dir }) else { return }
        accountSettings.manualConfigDirs.append(dir)
        settingsChanged()
    }

    func removeManualConfigDir(_ dir: String) {
        accountSettings.manualConfigDirs.removeAll { $0 == dir }
        accountSettings.renames[dir] = nil
        settingsChanged()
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

    private func settingsChanged() {
        if persistsSettings {
            UserDefaults.standard.set(try? JSONEncoder().encode(accountSettings), forKey: Self.settingsKey)
        }
        reloadPipeline()
    }

    private static func makePipeline(calendar: Calendar, accounts: [ClaudeAccount]) throws -> (Refresher, Aggregator) {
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

        let aggregator = Aggregator(store: store, prices: PriceStore.load(customURL: customPricesURL), calendar: calendar)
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
