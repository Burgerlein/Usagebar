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
        let accounts = [
            state(.claude, "/a", "Claude Arbeit", 84, 61, h(1.75), h(68)),
            state(.claude, "/b", "Claude Privat", 22, 35, h(3.5), h(150)),
            state(.claude, "/c", "Claude Config", 0, 12, nil, h(119), stale: true,
                  problem: "Login abgelaufen – Claude einmal starten"),
            state(.codex, "codex", "Codex", 2, 100, h(0.6), h(119.2)),
            state(.gemini, "antigravity", "Gemini · Antigravity", 45, 18, h(3), nil),
        ]
        let totals = Totals(
            today: Money(usd: 47.2, unpricedTokens: 1200),
            week: Money(usd: 213.8),
            byProviderToday: [.claude: Money(usd: 39.5), .codex: Money(usd: 7.7)]
        )
        return AppModel(preview: accounts, totals: totals, at: now)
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
