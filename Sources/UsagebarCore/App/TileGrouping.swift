import Foundation

/// One popover tile: all accounts of a provider that are distinct subscriptions.
public struct ProviderTile: Sendable {
    public let provider: Provider
    public let members: [AccountState]
    public init(provider: Provider, members: [AccountState]) { self.provider = provider; self.members = members }
}

/// Groups the account states into one tile per provider (claude, codex, gemini) and collapses logins that are
/// really the same subscription (identical 5h and week readings, e.g. Codex detected twice by Paseo).
public enum TileGrouping {
    static let order: [Provider] = [.claude, .codex, .gemini]
    static let percentTolerance = 0.5
    static let resetTolerance: TimeInterval = 120
    /// Readings fetched at different times may differ by the usage in between (never downwards).
    static let growthTolerance = 5.0

    public static func group(_ states: [AccountState], now: Date) -> [ProviderTile] {
        order.compactMap { provider in
            var members = states.filter { $0.account.provider == provider }
            guard !members.isEmpty else { return nil }
            // Main account first: for Codex the login under the key "codex"; otherwise discovery order.
            if provider == .codex, let main = members.firstIndex(where: { $0.account.key == "codex" }) {
                members.insert(members.remove(at: main), at: 0)
            }
            var kept: [AccountState] = []
            for member in members {
                if let index = kept.firstIndex(where: { sameSubscription($0, member, now: now) }) {
                    kept[index] = newestReading(kept[index], member)
                } else {
                    kept.append(member)
                }
            }
            if kept.contains(where: { $0.snapshot != nil }) {
                kept.removeAll { $0.snapshot == nil && $0.problem == nil }
            }
            return ProviderTile(provider: provider, members: kept)
        }
    }

    /// The kept member with the fresher of both snapshots.
    static func newestReading(_ kept: AccountState, _ duplicate: AccountState) -> AccountState {
        guard let new = duplicate.snapshot, let old = kept.snapshot, new.takenAt > old.takenAt else { return kept }
        return AccountState(account: kept.account, name: kept.name, snapshot: new, problem: kept.problem)
    }

    /// Both have a snapshot, the 5h and week windows reset at the same time (±2 min) and show the same usage:
    /// equal (±0.5) or, for readings fetched at different times, the newer at most 5 points above the older.
    static func sameSubscription(_ a: AccountState, _ b: AccountState, now: Date) -> Bool {
        guard let sa = a.snapshot, let sb = b.snapshot else { return false }
        let (older, newer) = sa.takenAt <= sb.takenAt ? (sa, sb) : (sb, sa)
        return [Aggregator.fiveHourMinutes, Aggregator.weekMinutes].allSatisfy { minutes in
            guard let wo = older.windows.first(where: { $0.minutes == minutes }),
                  let wn = newer.windows.first(where: { $0.minutes == minutes }) else { return false }
            let growth = wn.effectivePercent(now: now) - wo.effectivePercent(now: now)
            let maxGrowth = older.takenAt == newer.takenAt ? percentTolerance : growthTolerance
            guard growth >= -percentTolerance, growth <= maxGrowth else { return false }
            switch (wo.resetsAt, wn.resetsAt) {
            case (nil, nil): return true
            case let (ro?, rn?): return abs(ro.timeIntervalSince(rn)) <= resetTolerance
            default: return false
            }
        }
    }
}
