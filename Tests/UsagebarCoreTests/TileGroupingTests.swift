import Testing
import Foundation
@testable import UsagebarCore

struct TileGroupingTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func state(_ provider: Provider, _ key: String, _ five: Double?, _ week: Double = 8,
               fiveReset: TimeInterval = 3600, weekReset: TimeInterval = 86_400, age: TimeInterval = 0,
               problem: String? = nil) -> AccountState {
        let id = AccountID(provider: provider, key: key)
        let snapshot = five.map {
            LimitSnapshot(account: id, takenAt: now.addingTimeInterval(-age), windows: [
                LimitWindow(name: "5h", minutes: 300, usedPercent: $0, resetsAt: now.addingTimeInterval(fiveReset)),
                LimitWindow(name: "Woche", minutes: 10080, usedPercent: week, resetsAt: now.addingTimeInterval(weekReset)),
            ], stale: false)
        }
        return AccountState(account: id, name: key, snapshot: snapshot, problem: problem)
    }

    func keys(_ tiles: [ProviderTile]) -> [[String]] { tiles.map { $0.members.map(\.account.key) } }

    @Test func emptyInputGivesNoTiles() {
        #expect(TileGrouping.group([], now: now).isEmpty)
    }

    @Test func codexIdenticalReadingsCollapseToMainAccount() {
        let tiles = TileGrouping.group([
            state(.codex, "managed", 43, 8, fiveReset: 3630),
            state(.codex, "codex", 43.3, 8, fiveReset: 3600),
        ], now: now)
        #expect(tiles.map(\.provider) == [.codex])
        #expect(keys(tiles) == [["codex"]])
    }

    @Test func codexDifferentReadingsStaySeparate() {
        let tiles = TileGrouping.group([
            state(.codex, "codex", 43, 8),
            state(.codex, "managed", 12, 8),
        ], now: now)
        #expect(keys(tiles) == [["codex", "managed"]])
    }

    /// Live case: ZeroSub fetched both logins 10 minutes apart; usage grew in between, resets are identical.
    @Test func sameSubscriptionReadAtDifferentTimesCollapsesToNewestReading() {
        let tiles = TileGrouping.group([
            state(.codex, "codex", 43, 8, age: 600),
            state(.codex, "managed", 44, 8, age: 0),
        ], now: now)
        #expect(keys(tiles) == [["codex"]])
        let five = tiles[0].members[0].snapshot?.windows.first { $0.minutes == 300 }
        #expect(five?.usedPercent == 44)
    }

    /// Usage never drops within a window: an older reading above a newer one means two subscriptions.
    @Test func olderHigherReadingStaysSeparate() {
        let tiles = TileGrouping.group([
            state(.codex, "codex", 44, 8, age: 600),
            state(.codex, "managed", 40, 8, age: 0),
        ], now: now)
        #expect(keys(tiles) == [["codex", "managed"]])
    }

    @Test func differentResetTimesStaySeparate() {
        let tiles = TileGrouping.group([
            state(.codex, "codex", 43, 8, fiveReset: 3600),
            state(.codex, "managed", 43, 8, fiveReset: 3600 + 600),
        ], now: now)
        #expect(keys(tiles) == [["codex", "managed"]])
    }

    @Test func claudeTwoDifferentAccountsGiveTwoMembers() {
        let tiles = TileGrouping.group([
            state(.claude, "/a", 22, 56),
            state(.claude, "/b", 80, 10),
        ], now: now)
        #expect(tiles.map(\.provider) == [.claude])
        #expect(keys(tiles) == [["/a", "/b"]])
    }

    @Test func providersOrderedClaudeCodexGemini() {
        let tiles = TileGrouping.group([
            state(.gemini, "antigravity", 1),
            state(.codex, "codex", 2),
            state(.claude, "/a", 3),
            state(.claude, "/b", 4),
        ], now: now)
        #expect(tiles.map(\.provider) == [.claude, .codex, .gemini])
        #expect(keys(tiles) == [["/a", "/b"], ["codex"], ["antigravity"]])
    }

    @Test func membersWithoutSnapshotDroppedOnlyWithoutProblem() {
        let tiles = TileGrouping.group([
            state(.codex, "codex", 43),
            state(.codex, "silent", nil),
            state(.claude, "/a", 10),
            state(.claude, "/b", nil, problem: "Login abgelaufen"),
        ], now: now)
        #expect(keys(tiles) == [["/a", "/b"], ["codex"]])
    }

    @Test func membersWithoutSnapshotKeptWhenNoneHasOne() {
        let tiles = TileGrouping.group([state(.codex, "codex", nil), state(.codex, "managed", nil)], now: now)
        #expect(keys(tiles) == [["codex", "managed"]])
    }
}
