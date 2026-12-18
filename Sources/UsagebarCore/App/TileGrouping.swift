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

    public static func group(_ states: [AccountState], now: Date) -> [ProviderTile] {
        order.compactMap { provider in
            var members = states.filter { $0.account.provider == provider }
            guard !members.isEmpty else { return nil }
            // Main account first: for Codex the login under the key "codex"; otherwise discovery order.
            if provider == .codex, let main = members.firstIndex(where: { $0.account.key == "codex" }) {
                members.insert(members.remove(at: main), at: 0)
            }
            var kept: [AccountState] = []
            for member in members where !kept.contains(where: { sameSubscription($0, member, now: now) }) {
                kept.append(member)
            }
            if kept.contains(where: { $0.snapshot != nil }) {
                kept.removeAll { $0.snapshot == nil && $0.problem == nil }
            }
            return ProviderTile(provider: provider, members: kept)
        }
    }

    /// Both have a snapshot and equal 5h and week windows (percent ±0.5, reset ±2 min).
    static func sameSubscription(_ a: AccountState, _ b: AccountState, now: Date) -> Bool {
        guard let sa = a.snapshot, let sb = b.snapshot else { return false }
        return [Aggregator.fiveHourMinutes, Aggregator.weekMinutes].allSatisfy { minutes in
            guard let wa = sa.windows.first(where: { $0.minutes == minutes }),
                  let wb = sb.windows.first(where: { $0.minutes == minutes }) else { return false }
            guard abs(wa.effectivePercent(now: now) - wb.effectivePercent(now: now)) <= percentTolerance else { return false }
            switch (wa.resetsAt, wb.resetsAt) {
            case (nil, nil): return true
            case let (ra?, rb?): return abs(ra.timeIntervalSince(rb)) <= resetTolerance
            default: return false
            }
        }
    }
}
