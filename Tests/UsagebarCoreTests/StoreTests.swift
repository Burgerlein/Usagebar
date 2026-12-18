import Testing
import Foundation
@testable import UsagebarCore

struct StoreTests {
    private func event(_ id: String, at t: TimeInterval, provider: Provider = .claude) -> UsageEvent {
        UsageEvent(id: id, provider: provider, model: "m", timestamp: Date(timeIntervalSince1970: t),
                   tokens: TokenUsage(input: 1, output: 2, cacheWrite: 3, cacheRead: 4))
    }

    @Test func duplicateEventIDStoredOnce() throws {
        let store = try Store(path: ":memory:")
        try store.insert([event("a", at: 100), event("a", at: 100)])
        try store.insert([event("a", at: 100), event("b", at: 200)])
        let all = try store.events(from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 1000))
        #expect(all.map(\.id) == ["a", "b"])
        #expect(all[0] == event("a", at: 100))
    }

    @Test func duplicateIDKeepsMaxTokenCountsAndCountsOnlyNewRows() throws {
        let store = try Store(path: ":memory:")
        func streamed(output: Int, cacheRead: Int) -> UsageEvent {
            UsageEvent(id: "a", provider: .claude, model: "m", timestamp: Date(timeIntervalSince1970: 100),
                       tokens: TokenUsage(input: 1, output: output, cacheWrite: 3, cacheRead: cacheRead, cacheWrite1h: 5))
        }
        #expect(try store.insert([streamed(output: 10, cacheRead: 9)]) == 1)
        #expect(try store.insert([streamed(output: 300, cacheRead: 4)]) == 0)
        #expect(try store.insert([streamed(output: 50, cacheRead: 2), event("b", at: 200)]) == 1)
        let all = try store.events(from: .distantPast, to: .distantFuture)
        #expect(all.count == 2)
        #expect(all[0].tokens == TokenUsage(input: 1, output: 300, cacheWrite: 3, cacheRead: 9, cacheWrite1h: 5))
    }

    @Test func oneHourCacheWritesRoundTrip() throws {
        let store = try Store(path: ":memory:")
        let e = UsageEvent(id: "x", provider: .claude, model: "m", timestamp: Date(timeIntervalSince1970: 5),
                           tokens: TokenUsage(input: 1, output: 2, cacheWrite: 3, cacheRead: 4, cacheWrite1h: 5))
        try store.insert([e])
        #expect(try store.events(from: .distantPast, to: .distantFuture) == [e])
    }

    @Test func eventsFilteredByTimeHalfOpen() throws {
        let store = try Store(path: ":memory:")
        try store.insert([event("c", at: 300), event("a", at: 100), event("b", at: 200)])
        let got = try store.events(from: Date(timeIntervalSince1970: 100), to: Date(timeIntervalSince1970: 300))
        #expect(got.map(\.id) == ["a", "b"])
    }

    @Test func snapshotAccountsAreDistinct() throws {
        let store = try Store(path: ":memory:")
        #expect(try store.snapshotAccounts().isEmpty)
        let a = AccountID(provider: .claude, key: "/a")
        let b = AccountID(provider: .codex, key: "codex")
        for (acct, t) in [(a, 1.0), (a, 2.0), (b, 3.0)] {
            try store.insert(LimitSnapshot(account: acct, takenAt: Date(timeIntervalSince1970: t), windows: [], stale: false))
        }
        #expect(Set(try store.snapshotAccounts()) == [a, b])
        #expect(try store.snapshotAccounts().count == 2)
    }

    @Test func earliestEventDate() throws {
        let store = try Store(path: ":memory:")
        #expect(try store.earliestEventDate() == nil)
        try store.insert([event("b", at: 200), event("a", at: 100)])
        #expect(try store.earliestEventDate() == Date(timeIntervalSince1970: 100))
    }

    @Test func snapshotRoundtripAndLatest() throws {
        let store = try Store(path: ":memory:")
        let acct = AccountID(provider: .claude, key: "/home/.claude")
        let other = AccountID(provider: .codex, key: "codex")
        let w = [LimitWindow(name: "5h", minutes: 300, usedPercent: 42.5, resetsAt: Date(timeIntervalSince1970: 5000)),
                 LimitWindow(name: "7d", minutes: 10080, usedPercent: 10, resetsAt: nil)]
        let s1 = LimitSnapshot(account: acct, takenAt: Date(timeIntervalSince1970: 100), windows: w, stale: false)
        let s2 = LimitSnapshot(account: acct, takenAt: Date(timeIntervalSince1970: 200), windows: [], stale: true)
        try store.insert(s1); try store.insert(s2)
        try store.insert(LimitSnapshot(account: other, takenAt: Date(timeIntervalSince1970: 150), windows: w, stale: false))
        let got = try store.snapshots(account: acct, from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 1000))
        #expect(got == [s1, s2])
        #expect(try store.latestSnapshot(account: acct) == s2)
        #expect(try store.latestSnapshot(account: AccountID(provider: .gemini, key: "x")) == nil)
    }

    @Test func offsetRoundtripAndReplace() throws {
        let store = try Store(path: ":memory:")
        #expect(try store.offset(for: "/f") == nil)
        let o = FileOffset(offset: 10, size: 20, mtime: Date(timeIntervalSince1970: 30))
        try store.setOffset(o, for: "/f")
        #expect(try store.offset(for: "/f") == o)
        let o2 = FileOffset(offset: 15, size: 25, mtime: Date(timeIntervalSince1970: 35))
        try store.setOffset(o2, for: "/f")
        #expect(try store.offset(for: "/f") == o2)
    }
}
