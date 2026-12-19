import Testing
import Foundation
@testable import UsagebarCore

struct ClaudeCachedUsageReaderTests {
    /// Hand-written, neutral `.claude.json`: other keys must be ignored.
    static let config = #"""
    {
      "numStartups": 3,
      "oauthAccount": {"emailAddress": "someone@example.com"},
      "projects": {"/tmp/x": {"allowedTools": []}},
      "cachedUsageUtilization": {
        "fetchedAtMs": 1800000000000,
        "utilization": {
          "five_hour": {"utilization": 12, "utilization_precise": 12.4, "resets_at": "2027-01-15T10:00:00.000Z"},
          "seven_day": {"utilization": 40.5, "resets_at": "2027-01-20T08:00:00Z"},
          "seven_day_opus": {"utilization": 99, "resets_at": null},
          "extra_usage": null
        }
      }
    }
    """#

    private func tempHome() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("usagebar-cc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    @Test func parsesFiveHourAndWeekWindows() throws {
        let usage = try #require(ClaudeCachedUsageReader.parse(Data(Self.config.utf8)))
        #expect(usage.fetchedAt == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(usage.windows == [
            LimitWindow(name: "5h", minutes: 300, usedPercent: 12,
                        resetsAt: ISO8601DateFormatter().date(from: "2027-01-15T10:00:00Z")),
            LimitWindow(name: "Woche", minutes: 10080, usedPercent: 40.5,
                        resetsAt: ISO8601DateFormatter().date(from: "2027-01-20T08:00:00Z")),
        ])
    }

    @Test func missingResetIsNil() throws {
        let text = #"{"cachedUsageUtilization": {"fetchedAtMs": 1000, "utilization": {"five_hour": {"utilization": 5, "resets_at": null}}}}"#
        let usage = try #require(ClaudeCachedUsageReader.parse(Data(text.utf8)))
        #expect(usage.windows == [LimitWindow(name: "5h", minutes: 300, usedPercent: 5, resetsAt: nil)])
        #expect(usage.fetchedAt == Date(timeIntervalSince1970: 1))
    }

    @Test(arguments: [
        "nope",
        #"{"numStartups": 1}"#,
        #"{"cachedUsageUtilization": null}"#,
        #"{"cachedUsageUtilization": {"utilization": {"five_hour": {"utilization": 5}}}}"#,
        #"{"cachedUsageUtilization": {"fetchedAtMs": 1000, "utilization": {}}}"#,
        #"{"cachedUsageUtilization": {"fetchedAtMs": 1000, "utilization": {"five_hour": {"resets_at": null}}}}"#,
    ])
    func unusableContentYieldsNil(_ text: String) {
        #expect(ClaudeCachedUsageReader.parse(Data(text.utf8)) == nil)
    }

    @Test func standardAccountReadsHomeFile() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write(Self.config, to: home.appendingPathComponent(".claude.json"))
        let reader = ClaudeCachedUsageReader(home: home)
        let standard = ClaudeAccount(configDir: home.appendingPathComponent(".claude").path, name: "Standard")
        #expect(reader.read(standard)?.windows.count == 2)
        let slash = ClaudeAccount(configDir: home.appendingPathComponent(".claude").path + "/", name: "Standard")
        #expect(reader.read(slash)?.windows.count == 2)
    }

    @Test func otherAccountReadsFileInsideConfigDir() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let dir = home.appendingPathComponent(".claude-config/claude-test")
        try write(Self.config, to: dir.appendingPathComponent(".claude.json"))
        let reader = ClaudeCachedUsageReader(home: home)
        #expect(reader.read(ClaudeAccount(configDir: dir.path, name: "Test"))?.windows.count == 2)
        // The home file belongs to the standard account only.
        #expect(reader.read(ClaudeAccount(configDir: home.appendingPathComponent("other").path, name: "X")) == nil)
    }

    @Test func missingFileYieldsNil() throws {
        let home = try tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let reader = ClaudeCachedUsageReader(home: home)
        #expect(reader.read(ClaudeAccount(configDir: home.appendingPathComponent(".claude").path, name: "S")) == nil)
    }
}
