import Foundation

/// The last limit reading Claude Code itself cached for an account.
public struct ClaudeCachedUsage: Equatable, Sendable {
    public let fetchedAt: Date
    public let windows: [LimitWindow]
    public init(fetchedAt: Date, windows: [LimitWindow]) { self.fetchedAt = fetchedAt; self.windows = windows }
}

public protocol ClaudeCachedUsageReading: Sendable {
    func read(_ account: ClaudeAccount) -> ClaudeCachedUsage?
}

/// Read-only access to `cachedUsageUtilization` in Claude Code's `.claude.json` (`~/.claude.json` for `~/.claude`,
/// else `<configDir>/.claude.json`). Nothing else from that file is read or kept.
public struct ClaudeCachedUsageReader: ClaudeCachedUsageReading {
    private let home: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    public func read(_ account: ClaudeAccount) -> ClaudeCachedUsage? {
        guard let data = try? Data(contentsOf: Self.file(configDir: account.configDir, home: home)) else { return nil }
        return Self.parse(data)
    }

    static func file(configDir: String, home: URL) -> URL {
        let dir = URL(fileURLWithPath: configDir).standardizedFileURL
        if dir.path == home.appendingPathComponent(".claude").standardizedFileURL.path {
            return home.appendingPathComponent(".claude.json")
        }
        return dir.appendingPathComponent(".claude.json")
    }

    static func parse(_ data: Data) -> ClaudeCachedUsage? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let cached = root["cachedUsageUtilization"] as? [String: Any],
              let fetchedMs = (cached["fetchedAtMs"] as? NSNumber)?.doubleValue,
              let utilization = cached["utilization"] as? [String: Any] else { return nil }
        let specs: [(key: String, name: String, minutes: Int)] = [("five_hour", "5h", 300), ("seven_day", "Woche", 10080)]
        let windows: [LimitWindow] = specs.compactMap { spec in
            guard let obj = utilization[spec.key] as? [String: Any],
                  let used = (obj["utilization"] as? NSNumber)?.doubleValue else { return nil }
            return LimitWindow(name: spec.name, minutes: spec.minutes, usedPercent: used,
                               resetsAt: (obj["resets_at"] as? String).flatMap(parseDate))
        }
        guard !windows.isEmpty else { return nil }
        return ClaudeCachedUsage(fetchedAt: Date(timeIntervalSince1970: fetchedMs / 1000), windows: windows)
    }

    private static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        return ISO8601DateFormatter().date(from: s)
    }
}
