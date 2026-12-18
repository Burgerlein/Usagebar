import Foundation

public struct Money: Equatable, Sendable {
    public var usd: Double
    /// Sum of all token kinds of events whose model has no price.
    public var unpricedTokens: Int
    public init(usd: Double = 0, unpricedTokens: Int = 0) { self.usd = usd; self.unpricedTokens = unpricedTokens }
}

public struct Totals: Sendable {
    public let today: Money
    /// Monday 00:00 of the current week through now.
    public let week: Money
    public let byProviderToday: [Provider: Money]
    public init(today: Money, week: Money, byProviderToday: [Provider: Money]) {
        self.today = today; self.week = week; self.byProviderToday = byProviderToday
    }
}

public enum StatsRange: CaseIterable, Sendable { case d7, d14, d30, all }

public struct StatsSummary: Sendable {
    public let total: Money
    public let perDay: Money
    public let maxDay: (date: Date, money: Money)?
    public let fiveHourHits: Int
    /// One bucket per calendar day (month for `.all`), including empty ones.
    public let bars: [(bucketStart: Date, byProvider: [Provider: Double])]
    /// Per account: last snapshot of the day (week-start max for `.all`) of the 10080-min window.
    public let weeklyLines: [AccountID: [(date: Date, percent: Double)]]
    public init(total: Money, perDay: Money, maxDay: (date: Date, money: Money)?, fiveHourHits: Int,
                bars: [(bucketStart: Date, byProvider: [Provider: Double])],
                weeklyLines: [AccountID: [(date: Date, percent: Double)]]) {
        self.total = total; self.perDay = perDay; self.maxDay = maxDay; self.fiveHourHits = fiveHourHits
        self.bars = bars; self.weeklyLines = weeklyLines
    }
}

public struct Aggregator: Sendable {
    public static let fiveHourMinutes = 300
    public static let weekMinutes = 10080

    private let store: Store
    private let prices: PriceTable
    private let calendar: Calendar

    public init(store: Store, prices: PriceTable, calendar: Calendar) {
        var cal = calendar
        cal.firstWeekday = 2
        self.store = store; self.prices = prices; self.calendar = cal
    }

    // MARK: Totals

    public func totals(now: Date) throws -> Totals {
        let dayStart = calendar.startOfDay(for: now)
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? dayStart
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: dayStart)!
        let events = try store.events(from: min(weekStart, dayStart), to: tomorrow).filter { $0.timestamp <= now }
        var today = Money(), week = Money()
        var byProvider: [Provider: Money] = [:]
        for e in events {
            if e.timestamp >= weekStart { add(e, to: &week) }
            if e.timestamp >= dayStart {
                add(e, to: &today)
                add(e, to: &byProvider[e.provider, default: Money()])
            }
        }
        return Totals(today: today, week: week, byProviderToday: byProvider)
    }

    // MARK: Stats

    public func stats(_ range: StatsRange, now: Date) throws -> StatsSummary {
        let today = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: today)!
        let accounts = try store.snapshotAccounts()
        let earliestEvent = try store.earliestEventDate()

        var snapshotsByAccount: [AccountID: [LimitSnapshot]] = [:]
        let start: Date
        let monthly = range == .all
        switch range {
        case .d7, .d14, .d30:
            let n = range == .d7 ? 7 : range == .d14 ? 14 : 30
            start = calendar.date(byAdding: .day, value: -(n - 1), to: today)!
        case .all:
            for a in accounts {
                snapshotsByAccount[a] = try store.snapshots(account: a, from: .distantPast, to: end)
                    .filter { $0.takenAt < end }
            }
            let earliestSnapshot = snapshotsByAccount.values.compactMap { $0.first?.takenAt }.min()
            guard let first = [earliestEvent, earliestSnapshot].compactMap({ $0 }).min() else {
                return StatsSummary(total: Money(), perDay: Money(), maxDay: nil, fiveHourHits: 0, bars: [], weeklyLines: [:])
            }
            start = calendar.dateInterval(of: .month, for: first)!.start
        }
        if !monthly {
            for a in accounts {
                snapshotsByAccount[a] = try store.snapshots(account: a, from: start, to: end).filter { $0.takenAt < end }
            }
        }

        // Events -> totals, per-day money, bars.
        var total = Money()
        var perDayMoney: [Date: Money] = [:]
        var barValues: [Date: [Provider: Double]] = [:]
        for e in try store.events(from: start, to: end) where e.timestamp <= now {
            add(e, to: &total)
            let day = calendar.startOfDay(for: e.timestamp)
            add(e, to: &perDayMoney[day, default: Money()])
            if let cost = prices.cost(e.tokens, model: e.model) {
                let bucket = monthly ? calendar.dateInterval(of: .month, for: e.timestamp)!.start : day
                barValues[bucket, default: [:]][e.provider, default: 0] += cost
            }
        }
        var bars: [(bucketStart: Date, byProvider: [Provider: Double])] = []
        var cursor = start
        while cursor < end {
            bars.append((cursor, barValues[cursor] ?? [:]))
            cursor = calendar.date(byAdding: monthly ? .month : .day, value: 1, to: cursor)!
        }

        // perDay: calendar days in the range (.all: from the first event's day through today).
        let rangeStartDay = monthly ? calendar.startOfDay(for: earliestEvent ?? today) : start
        let days = max(1, calendar.dateComponents([.day], from: rangeStartDay, to: today).day! + 1)
        let perDay = Money(usd: total.usd / Double(days), unpricedTokens: total.unpricedTokens / days)

        let maxDay = perDayMoney.max { a, b in
            a.value.usd != b.value.usd ? a.value.usd < b.value.usd : a.key > b.key
        }.flatMap { $0.value.usd > 0 ? (date: $0.key, money: $0.value) : nil }

        // Limits.
        var fiveHourHits = 0
        var weeklyLines: [AccountID: [(date: Date, percent: Double)]] = [:]
        for (account, snapshots) in snapshotsByAccount {
            fiveHourHits += countFiveHourHits(snapshots)
            let line = weeklyLine(snapshots, monthly: monthly)
            if !line.isEmpty { weeklyLines[account] = line }
        }

        return StatsSummary(total: total, perDay: perDay, maxDay: maxDay, fiveHourHits: fiveHourHits,
                            bars: bars, weeklyLines: weeklyLines)
    }

    // MARK: Helpers

    private func add(_ e: UsageEvent, to money: inout Money) {
        if let cost = prices.cost(e.tokens, model: e.model) {
            money.usd += cost
        } else {
            let t = e.tokens
            money.unpricedTokens += t.input + t.output + t.cacheWrite + t.cacheRead + t.cacheWrite1h
        }
    }

    /// Reset times reported for the same 5h window jitter (sub-second up to minutes); within this tolerance
    /// they are the same window.
    static let resetTolerance: TimeInterval = 10 * 60

    /// Hits = snapshots whose 5h window is at >= 100 %. Hits whose `resetsAt` lie within `resetTolerance`
    /// count once; consecutive hits without `resetsAt` (no non-hit snapshot in between) count once as well.
    private func countFiveHourHits(_ snapshots: [LimitSnapshot]) -> Int {
        var seen: [Date] = []
        var previousWasNil = false
        var count = 0
        for s in snapshots {
            guard let w = s.windows.first(where: { $0.minutes == Self.fiveHourMinutes }), w.usedPercent >= 100 else {
                previousWasNil = false
                continue
            }
            if let reset = w.resetsAt {
                if !seen.contains(where: { abs($0.timeIntervalSince(reset)) <= Self.resetTolerance }) {
                    seen.append(reset)
                    count += 1
                }
                previousWasNil = false
            } else {
                if !previousWasNil { count += 1 }
                previousWasNil = true
            }
        }
        return count
    }

    /// Daily: last snapshot of each day. Monthly (`.all`): max per Monday-based week.
    private func weeklyLine(_ snapshots: [LimitSnapshot], monthly: Bool) -> [(date: Date, percent: Double)] {
        var buckets: [Date: Double] = [:]
        for s in snapshots { // ordered by takenAt, so a later one overwrites within a day
            guard let w = s.windows.first(where: { $0.minutes == Self.weekMinutes }) else { continue }
            if monthly {
                let week = calendar.dateInterval(of: .weekOfYear, for: s.takenAt)!.start
                buckets[week] = max(buckets[week] ?? 0, w.usedPercent)
            } else {
                buckets[calendar.startOfDay(for: s.takenAt)] = w.usedPercent
            }
        }
        return buckets.sorted { $0.key < $1.key }.map { (date: $0.key, percent: $0.value) }
    }
}
