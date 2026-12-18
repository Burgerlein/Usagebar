import Testing
import Foundation
@testable import UsagebarCore

struct ZeroSubUsageReaderTests {
    static let home = URL(fileURLWithPath: "/Users/test")

    static let usage = #"""
    {
      "claude-main": {"fetchedAt": "2026-12-18T12:41:28.649Z", "error": null, "cached": false, "retryAt": null,
        "windows": [
          {"id": "five_hour", "label": "5-hour", "usedPercent": 18, "windowDurationMins": null, "resetsAt": "2026-12-18T15:50:00.000Z"},
          {"id": "seven_day", "label": "Weekly", "usedPercent": 56, "windowDurationMins": null, "resetsAt": "2026-12-21T18:00:00.000Z"},
          {"id": "weekly_fable", "label": "Weekly · Fable", "usedPercent": 0, "resetsAt": "2026-12-21T18:00:00.000Z"}
        ]},
      "claude-aaaaaaaaaaaa": {"fetchedAt": "2026-12-18T12:30:36.480Z", "error": "HTTP 429", "cached": true,
        "windows": [{"id": "five_hour", "usedPercent": 0, "resetsAt": null}]},
      "codex-main": {"fetchedAt": "2026-12-18T12:40:07Z", "error": null,
        "windows": [{"id": "primary", "usedPercent": 38, "resetsAt": "2026-12-18T16:42:10.000Z"},
                    {"id": "secondary", "usedPercent": 7, "resetsAt": "2026-12-23T23:44:04.000Z"}]},
      "codex-bbbbbbbbbbbb": {"fetchedAt": "2026-12-18T12:40:12.066Z", "error": null,
        "windows": [{"id": "primary", "usedPercent": 12.5}]},
      "broken": 42
    }
    """#

    static let state = #"""
    {
      "secretStuff": {"token": "must-not-matter"},
      "accounts": [
        {"id": "codex-main", "family": "codex", "label": "Privat - Codex", "home": null, "kind": "main", "token": "x"},
        {"id": "claude-main", "family": "claude", "label": "Arbeit", "home": null, "kind": "main"},
        {"id": "claude-aaaaaaaaaaaa", "family": "claude", "label": "privat",
         "home": "/Users/test/.claude-config/claude-a1b2c3d4/", "kind": "managed"},
        {"id": "codex-bbbbbbbbbbbb", "family": "codex", "label": "me@example.com",
         "home": "/Users/test/.paseo/zerosub/homes/codex-bbbbbbbbbbbb", "kind": "managed"},
        {"id": "agy-main", "family": "antigravity", "label": "Antigravity", "home": null, "kind": "main"},
        {"family": "claude"}
      ]
    }
    """#

    private func paseoHome(usage: String? = Self.usage, state: String? = Self.state) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zerosub-\(UUID().uuidString)")
        let zs = dir.appendingPathComponent("zerosub")
        try FileManager.default.createDirectory(at: zs, withIntermediateDirectories: true)
        if let usage { try usage.write(to: zs.appendingPathComponent("usage.json"), atomically: true, encoding: .utf8) }
        if let state { try state.write(to: zs.appendingPathComponent("state.json"), atomically: true, encoding: .utf8) }
        return dir
    }

    private func date(_ s: String) -> Date {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)!
    }

    @Test func mapsAccountsToUsagebarIDs() throws {
        let data = ZeroSubUsageReader(paseoHome: try paseoHome(), home: Self.home).read()
        #expect(data.accounts.map(\.account) == [
            AccountID(provider: .codex, key: "codex"),
            AccountID(provider: .claude, key: "/Users/test/.claude"),
            AccountID(provider: .claude, key: "/Users/test/.claude-config/claude-a1b2c3d4"),
            AccountID(provider: .codex, key: "codex-bbbbbbbbbbbb"),
        ])
        #expect(data.accounts.map(\.label) == ["Privat - Codex", "Arbeit", "privat", "me@example.com"])
        #expect(data.accounts.map(\.managed) == [false, false, true, true])
        #expect(data.accounts[3].home == "/Users/test/.paseo/zerosub/homes/codex-bbbbbbbbbbbb")
    }

    @Test func mapsWindowsAndIgnoresUnknownIDs() throws {
        let data = ZeroSubUsageReader(paseoHome: try paseoHome(), home: Self.home).read()
        let main = try #require(data.account(for: AccountID(provider: .claude, key: "/Users/test/.claude")))
        let reading = try #require(main.reading)
        #expect(reading.fetchedAt == date("2026-12-18T12:41:28.649Z"))
        #expect(reading.error == nil)
        #expect(reading.windows == [
            LimitWindow(name: "5h", minutes: 300, usedPercent: 18, resetsAt: date("2026-12-18T15:50:00.000Z")),
            LimitWindow(name: "Woche", minutes: 10080, usedPercent: 56, resetsAt: date("2026-12-21T18:00:00.000Z")),
        ])
        #expect(reading.snapshot(account: main.account) == LimitSnapshot(
            account: main.account, takenAt: reading.fetchedAt, windows: reading.windows, stale: false))

        let codex = try #require(data.account(for: AccountID(provider: .codex, key: "codex"))?.reading)
        #expect(codex.windows.map(\.name) == ["5h", "Woche"])
        #expect(codex.windows.map(\.usedPercent) == [38, 7])
        #expect(codex.fetchedAt == date("2026-12-18T12:40:07Z"))

        let managed = try #require(data.account(for: AccountID(provider: .codex, key: "codex-bbbbbbbbbbbb"))?.reading)
        #expect(managed.windows == [LimitWindow(name: "5h", minutes: 300, usedPercent: 12.5, resetsAt: nil)])
    }

    @Test func keepsErrorAndMatchesConfigDirLoosely() throws {
        let data = ZeroSubUsageReader(paseoHome: try paseoHome(), home: Self.home).read()
        // Trailing slash in state.json and in the config dir both match.
        let entry = try #require(data.account(for: AccountID(provider: .claude,
                                                             key: "/Users/test/.claude-config/claude-a1b2c3d4/")))
        #expect(entry.reading?.error == "HTTP 429")
        #expect(entry.reading?.windows == [LimitWindow(name: "5h", minutes: 300, usedPercent: 0, resetsAt: nil)])
        #expect(data.account(for: AccountID(provider: .claude, key: "/nowhere")) == nil)
    }

    @Test func missingFilesYieldNoData() throws {
        #expect(ZeroSubUsageReader(paseoHome: try paseoHome(usage: nil, state: nil), home: Self.home).read().accounts.isEmpty)
        // No usage.json: accounts (labels) still known, no readings.
        let noUsage = ZeroSubUsageReader(paseoHome: try paseoHome(usage: nil), home: Self.home).read()
        #expect(noUsage.accounts.count == 4)
        #expect(noUsage.accounts.allSatisfy { $0.reading == nil })
        // Garbage files are tolerated.
        #expect(ZeroSubUsageReader(paseoHome: try paseoHome(usage: "nope", state: "[1,2"), home: Self.home)
            .read().accounts.isEmpty)
    }

    @Test func labelsBecomeDefaultNamesAndAddUndiscoveredAccounts() throws {
        let data = ZeroSubUsageReader(paseoHome: try paseoHome(), home: Self.home).read()
        let discovered = [
            ClaudeAccount(configDir: "/Users/test/.claude", name: "Standard"),
            ClaudeAccount(configDir: "/Users/test/.claude-config/other", name: "other"),
        ]
        #expect(data.labeling(discovered) == [
            ClaudeAccount(configDir: "/Users/test/.claude", name: "Arbeit"),
            ClaudeAccount(configDir: "/Users/test/.claude-config/other", name: "other"),
            ClaudeAccount(configDir: "/Users/test/.claude-config/claude-a1b2c3d4", name: "privat"),
        ])
        #expect(ZeroSubData().labeling(discovered) == discovered)
    }
}
