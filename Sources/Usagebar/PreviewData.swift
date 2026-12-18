import SwiftUI
import UsagebarCore

/// Fixed sample data for `--preview` (mirrors the approved mockup).
enum PreviewData {
    @MainActor static func model(now: Date = Date()) -> AppModel {
        func h(_ hours: Double) -> Date { now.addingTimeInterval(hours * 3600) }
        func state(_ provider: Provider, _ key: String, _ name: String, _ fiveHour: Double, _ week: Double,
                   _ resetFive: Date?, _ resetWeek: Date?, stale: Bool = false, problem: String? = nil) -> AccountState {
            let id = AccountID(provider: provider, key: key)
            let snapshot = LimitSnapshot(account: id, takenAt: now, windows: [
                LimitWindow(name: "5h", minutes: 300, usedPercent: fiveHour, resetsAt: resetFive),
                LimitWindow(name: "Woche", minutes: 10080, usedPercent: week, resetsAt: resetWeek),
            ], stale: stale)
            return AccountState(account: id, name: name, snapshot: snapshot, problem: problem)
        }
        func geminiState() -> AccountState {
            let id = AccountID(provider: .gemini, key: "antigravity")
            return AccountState(account: id, name: "Gemini · Antigravity", snapshot: LimitSnapshot(
                account: id, takenAt: now, windows: [
                    LimitWindow(name: "Gemini 5h", minutes: 300, usedPercent: 0, resetsAt: h(4.9)),
                    LimitWindow(name: "Gemini Woche", minutes: 10080, usedPercent: 98, resetsAt: h(53)),
                    LimitWindow(name: "Claude & GPT 5h", minutes: 300, usedPercent: 10, resetsAt: h(1)),
                    LimitWindow(name: "Claude & GPT Woche", minutes: 10080, usedPercent: 55, resetsAt: h(103)),
                ], stale: false), problem: nil)
        }
        let accounts = [
            state(.claude, "/a", "Claude Arbeit", 84, 61, h(1.75), h(68)),
            state(.claude, "/b", "Claude Privat", 22, 35, h(3.5), h(150)),
            state(.claude, "/c", "Claude Config", 0, 12, nil, h(119), stale: true,
                  problem: "Login abgelaufen – Claude einmal starten"),
            state(.codex, "codex", "Codex", 2, 100, h(0.6), h(119.2)),
            geminiState(),
            AccountState(account: AccountID(provider: .codex, key: "codex-managed"), name: "Codex Zweitlogin",
                         snapshot: nil, problem: "Noch keine Limits"),
        ]
        let totals = Totals(
            today: Money(usd: 47.2, unpricedTokens: 1200),
            week: Money(usd: 213.8),
            byProviderToday: [.claude: Money(usd: 39.5), .codex: Money(usd: 7.7)]
        )
        let stats = Dictionary(uniqueKeysWithValues: StatsRange.allCases.map {
            ($0, Self.stats($0, now: now, calendar: calendar))
        })
        return AppModel(preview: accounts, totals: totals, at: now, stats: stats)
    }

    private static let calendar: Calendar = {
        var c = Calendar.current
        c.firstWeekday = 2
        return c
    }()

    // MARK: Statistics (numbers from the mockup)

    /// Daily [Claude, Gemini, Codex] dollars, oldest first; the last entry is today.
    private static let dailyDollars: [[Double]] = [
        [12, 0, 2], [4, 0, 0], [31, 3, 6], [38, 2, 9], [29, 5, 4], [44, 1, 7], [33, 0, 5],
        [6, 0, 0], [2, 0, 0], [41, 4, 8], [58, 6, 8], [35, 2, 6], [39, 3, 5], [39.5, 0, 7.7],
    ]
    /// Weekly-window percent at day end per account key, oldest first.
    private static let dailyPercent: [String: [Double]] = [
        "/a": [12, 14, 22, 35, 48, 63, 74, 78, 80, 9, 28, 41, 52, 61],
        "/b": [5, 5, 9, 14, 20, 22, 26, 30, 30, 2, 8, 15, 27, 35],
        "/c": [0, 0, 0, 4, 4, 6, 8, 8, 8, 0, 3, 6, 9, 12],
        "antigravity": [0, 0, 3, 6, 10, 12, 12, 12, 12, 15, 18, 18, 18, 18],
        "codex": [20, 20, 24, 31, 35, 40, 44, 44, 44, 46, 0, 0, 1, 1],
    ]
    /// Monthly [Claude, Gemini, Codex] dollars, oldest first; the last entry is the current month.
    private static let monthlyDollars: [[Double]] = [
        [180, 0, 0], [260, 0, 20], [310, 0, 45], [290, 10, 60], [240, 15, 40],
        [330, 25, 70], [420, 30, 90], [560, 40, 110], [690, 55, 130], [480, 32, 98],
    ]
    /// Weekly peak percent per account key, oldest first; the last entry is the current week.
    private static let weeklyPeak: [String: [Double]] = [
        "/a": [55, 62, 70, 81, 100, 74, 68, 92, 100, 100, 85, 77, 96, 61],
        "/b": [20, 25, 31, 28, 40, 36, 30, 45, 52, 48, 41, 38, 44, 35],
        "/c": [0, 0, 5, 8, 12, 10, 6, 14, 18, 16, 12, 9, 15, 12],
        "antigravity": [5, 8, 12, 10, 14, 20, 22, 18, 25, 30, 24, 20, 22, 18],
        "codex": [30, 35, 28, 40, 52, 48, 44, 60, 58, 46, 50, 44, 40, 1],
    ]
    private static let lineAccounts: [String: Provider] = [
        "/a": .claude, "/b": .claude, "/c": .claude, "antigravity": .gemini, "codex": .codex,
    ]

    static func stats(_ range: StatsRange, now: Date, calendar: Calendar) -> StatsSummary {
        let monthly = range == .all
        let count = switch range { case .d7: 7; case .d14: 14; case .d30: 30; case .all: monthlyDollars.count }
        let unit: Calendar.Component = monthly ? .month : .day
        let current = monthly ? calendar.dateInterval(of: .month, for: now)!.start : calendar.startOfDay(for: now)
        let source = monthly ? monthlyDollars : dailyDollars
        // Oldest first; daily ranges longer than the sample repeat it.
        let bars = (0..<count).map { i in
            let values = source[(source.count - count % source.count + i) % source.count]
            let start = calendar.date(byAdding: unit, value: i - (count - 1), to: current)!
            return (bucketStart: start,
                    byProvider: [Provider.claude: values[0], .gemini: values[1], .codex: values[2]])
        }
        let total = bars.reduce(0) { $0 + $1.byProvider.values.reduce(0, +) }
        let days = monthly ? calendar.dateComponents([.day], from: bars[0].bucketStart, to: now).day! + 1 : count
        let maxBar = bars.max { $0.byProvider.values.reduce(0, +) < $1.byProvider.values.reduce(0, +) }!
        let maxDay = monthly
            ? (date: calendar.date(byAdding: .day, value: 13, to: maxBar.bucketStart)!, money: Money(usd: 96.3))
            : (date: maxBar.bucketStart, money: Money(usd: maxBar.byProvider.values.reduce(0, +)))

        let lineSource = monthly ? weeklyPeak : dailyPercent
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)!.start
        var lines: [AccountID: [(date: Date, percent: Double)]] = [:]
        for (key, provider) in lineAccounts {
            let values = lineSource[key]!
            let n = monthly ? values.count : count
            lines[AccountID(provider: provider, key: key)] = (0..<n).map { i in
                let date = monthly
                    ? calendar.date(byAdding: .weekOfYear, value: i - (n - 1), to: thisWeek)!
                    : calendar.date(byAdding: .day, value: i - (n - 1), to: current)!
                return (date: date, percent: values[(values.count - n % values.count + i) % values.count])
            }
        }
        let hits = switch range { case .d7: 1; case .d14: 3; case .d30: 7; case .all: 41 }
        return StatsSummary(total: Money(usd: total), perDay: Money(usd: total / Double(max(1, days))),
                            maxDay: maxDay, fiveHourHits: hits, bars: bars, weeklyLines: lines)
    }

    /// Colorful backdrop like the mockup's desktop, so the glass has something to refract.
    static var backdrop: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: "#2A1F4A"), Color(hex: "#0F1A2E")],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color(hex: "#FF9A5A"), .clear], center: UnitPoint(x: 0.15, y: 0.35),
                           startRadius: 0, endRadius: 320)
            RadialGradient(colors: [Color(hex: "#5B7CFA"), .clear], center: UnitPoint(x: 0.85, y: 0.2),
                           startRadius: 0, endRadius: 380)
            RadialGradient(colors: [Color(hex: "#1FB58F"), .clear], center: UnitPoint(x: 0.55, y: 0.85),
                           startRadius: 0, endRadius: 320)
        }
    }
}
