import Testing
import Foundation
@testable import UsagebarCore

struct AggregatorTests {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        c.firstWeekday = 2
        return c
    }()

    // $1 per 1M input tokens, nothing else (so 1_000_000 input tokens = $1).
    static let prices = try! PriceTable(json: Data("""
        {"models": {"m": {"input": 1, "output": 0, "cacheWrite": 0, "cacheRead": 0}}}
        """.utf8))

    func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
        Self.cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    func event(_ id: String, _ at: Date, model: String = "m", provider: Provider = .claude, input: Int = 1) -> UsageEvent {
        UsageEvent(id: id, provider: provider, model: model, timestamp: at,
                   tokens: TokenUsage(input: input, output: 0, cacheWrite: 0, cacheRead: 0))
    }

    func make(_ events: [UsageEvent] = [], snapshots: [LimitSnapshot] = []) throws -> Aggregator {
        let store = try Store(path: ":memory:")
        try store.insert(events)
        for s in snapshots { try store.insert(s) }
        return Aggregator(store: store, prices: Self.prices, calendar: Self.cal)
    }

    func snap(_ acct: AccountID, _ at: Date, five: Double? = nil, reset: Date? = nil, week: Double? = nil) -> LimitSnapshot {
        var w: [LimitWindow] = []
        if let five { w.append(LimitWindow(name: "5h", minutes: 300, usedPercent: five, resetsAt: reset)) }
        if let week { w.append(LimitWindow(name: "Woche", minutes: 10080, usedPercent: week, resetsAt: nil)) }
        return LimitSnapshot(account: acct, takenAt: at, windows: w, stale: false)
    }

    let acct = AccountID(provider: .claude, key: "/a")

    @Test func eventsAtDayBoundarySplitTodayAndYesterday() throws {
        // Thu 2026-12-17 23:59 vs Fri 2026-12-18 00:01
        let agg = try make([event("a", date(2026, 12, 17, 23, 59), input: 2_000_000),
                            event("b", date(2026, 12, 18, 0, 1), input: 1_000_000)])
        let t = try agg.totals(now: date(2026, 12, 18, 12))
        #expect(t.today.usd == 1.0)
        #expect(t.week.usd == 3.0)
        #expect(t.byProviderToday[.claude]?.usd == 1.0)
    }

    @Test func sundayNightBelongsToPreviousWeek() throws {
        // Sun 2026-12-13 23:59, Mon 2026-12-14 00:01, now Wed 2026-12-16
        let agg = try make([event("a", date(2026, 12, 13, 23, 59), input: 5_000_000),
                            event("b", date(2026, 12, 14, 0, 1), input: 1_000_000)])
        let t = try agg.totals(now: date(2026, 12, 16, 12))
        #expect(t.week.usd == 1.0)
        #expect(t.today.usd == 0)
    }

    @Test func unknownModelCountsUnpricedTokensNotUsd() throws {
        let agg = try make([event("a", date(2026, 12, 18, 9), model: "zzz", input: 7),
                            event("b", date(2026, 12, 18, 10), input: 1_000_000)])
        let t = try agg.totals(now: date(2026, 12, 18, 12))
        #expect(t.today.usd == 1.0)
        #expect(t.today.unpricedTokens == 7)
    }

    @Test func unpricedTokensIncludeOneHourCacheWrites() throws {
        let e = UsageEvent(id: "a", provider: .claude, model: "zzz", timestamp: date(2026, 12, 18, 9),
                           tokens: TokenUsage(input: 1, output: 2, cacheWrite: 3, cacheRead: 4, cacheWrite1h: 5))
        let t = try make([e]).totals(now: date(2026, 12, 18, 12))
        #expect(t.today.unpricedTokens == 15)
    }

    @Test func fiveHourHitsCountOncePerReset() throws {
        let r1 = date(2026, 12, 18, 14), r2 = date(2026, 12, 18, 20)
        let agg = try make(snapshots: [
            snap(acct, date(2026, 12, 18, 9), five: 100, reset: r1),
            snap(acct, date(2026, 12, 18, 10), five: 100, reset: r1),
            snap(acct, date(2026, 12, 18, 11), five: 120, reset: r1),
            snap(acct, date(2026, 12, 18, 15), five: 50, reset: r2),
            snap(acct, date(2026, 12, 18, 16), five: 100, reset: r2),
        ])
        let s = try agg.stats(.d7, now: date(2026, 12, 18, 17))
        #expect(s.fiveHourHits == 2)
    }

    @Test func fiveHourHitsWithJitteredResetCountOnce() throws {
        let r = date(2026, 12, 18, 14)
        let agg = try make(snapshots: [
            snap(acct, date(2026, 12, 18, 10), five: 100, reset: r),
            snap(acct, date(2026, 12, 18, 10, 5), five: 100, reset: r.addingTimeInterval(0.4)),
            snap(acct, date(2026, 12, 18, 10, 10), five: 100, reset: r.addingTimeInterval(-300)),
        ])
        #expect(try agg.stats(.d7, now: date(2026, 12, 18, 17)).fiveHourHits == 1)
    }

    @Test func nilResetHitsSeparatedByNonHitCountSeparately() throws {
        let agg = try make(snapshots: [
            snap(acct, date(2026, 12, 18, 9), five: 100),
            snap(acct, date(2026, 12, 18, 10), five: 100),
            snap(acct, date(2026, 12, 18, 11), five: 40),
            snap(acct, date(2026, 12, 18, 12), five: 100),
        ])
        #expect(try agg.stats(.d7, now: date(2026, 12, 18, 13)).fiveHourHits == 2)
    }

    @Test func maxDayNilWhenOnlyUnpricedAndFutureEventsIgnored() throws {
        let agg = try make([event("a", date(2026, 12, 18, 9), model: "zzz", input: 5),
                            event("b", date(2026, 12, 18, 18), input: 1_000_000)])
        let s = try agg.stats(.d7, now: date(2026, 12, 18, 12))
        #expect(s.maxDay == nil)
        #expect(s.total.usd == 0)
        #expect(s.total.unpricedTokens == 5)
    }

    @Test func d14HasFourteenDailyBucketsIncludingEmptyDays() throws {
        let agg = try make([event("a", date(2026, 12, 18, 9), input: 1_000_000)])
        let s = try agg.stats(.d14, now: date(2026, 12, 18, 12))
        #expect(s.bars.count == 14)
        #expect(s.bars.first?.bucketStart == date(2026, 12, 5))
        #expect(s.bars.last?.bucketStart == date(2026, 12, 18))
        #expect(s.bars.last?.byProvider[.claude] == 1.0)
        #expect(s.bars[0].byProvider.isEmpty)
        #expect(s.total.usd == 1.0)
        #expect(s.perDay.usd == 1.0 / 14)
        #expect(s.maxDay?.date == date(2026, 12, 18))
        #expect(s.maxDay?.money.usd == 1.0)
    }

    @Test func allUsesMonthlyBucketsIncludingEmptyMonths() throws {
        let agg = try make([event("a", date(2026, 10, 15, 9), input: 1_000_000),
                            event("b", date(2026, 12, 18, 9), input: 2_000_000)])
        let s = try agg.stats(.all, now: date(2026, 12, 18, 12))
        #expect(s.bars.map(\.bucketStart) == [date(2026, 10, 1), date(2026, 11, 1), date(2026, 12, 1)])
        #expect(s.bars[1].byProvider.isEmpty)
        #expect(s.total.usd == 3.0)
        // Oct 15 ... Dec 18 inclusive = 17 + 30 + 18 = 65 days
        #expect(abs(s.perDay.usd - 3.0 / 65) < 1e-12)
        #expect(s.maxDay?.date == date(2026, 12, 18))
    }

    @Test func emptyStoreGivesEmptyAllSummary() throws {
        let s = try make().stats(.all, now: date(2026, 12, 18, 12))
        #expect(s.bars.isEmpty)
        #expect(s.total.usd == 0)
        #expect(s.maxDay == nil)
        #expect(s.weeklyLines.isEmpty)
    }

    @Test func weeklyLinesDailyUsesLastSnapshotOfDay() throws {
        let agg = try make(snapshots: [
            snap(acct, date(2026, 12, 17, 9), week: 10),
            snap(acct, date(2026, 12, 17, 20), week: 14),
            snap(acct, date(2026, 12, 18, 8), week: 20),
        ])
        let s = try agg.stats(.d7, now: date(2026, 12, 18, 12))
        let line = try #require(s.weeklyLines[acct])
        #expect(line.map(\.date) == [date(2026, 12, 17), date(2026, 12, 18)])
        #expect(line.map(\.percent) == [14, 20])
    }

    @Test func weeklyLinesAllUsesWeeklyMaxWithMondayStart() throws {
        let agg = try make(snapshots: [
            snap(acct, date(2026, 12, 14, 9), week: 10),   // Mon
            snap(acct, date(2026, 12, 16, 9), week: 40),
            snap(acct, date(2026, 12, 18, 9), week: 30),
            snap(acct, date(2026, 12, 13, 9), week: 99),   // Sun -> previous week
        ])
        let s = try agg.stats(.all, now: date(2026, 12, 18, 12))
        let line = try #require(s.weeklyLines[acct])
        #expect(line.map(\.date) == [date(2026, 12, 7), date(2026, 12, 14)])
        #expect(line.map(\.percent) == [99, 40])
    }
}
