import Foundation

/// One limit reading the Paseo plugin ZeroSub persisted for an account.
public struct ZeroSubReading: Equatable, Sendable {
    public let fetchedAt: Date
    public let error: String?
    public let windows: [LimitWindow]
    public init(fetchedAt: Date, error: String?, windows: [LimitWindow]) {
        self.fetchedAt = fetchedAt; self.error = error; self.windows = windows
    }

    public func snapshot(account: AccountID) -> LimitSnapshot {
        LimitSnapshot(account: account, takenAt: fetchedAt, windows: windows, stale: false)
    }
}

/// A ZeroSub account mapped onto Usagebar's account IDs.
public struct ZeroSubAccount: Equatable, Sendable {
    public let account: AccountID
    public let label: String?
    /// The account's home dir (nil for the main account of its family).
    public let home: String?
    /// Added by ZeroSub ("managed"), not the family's main login.
    public let managed: Bool
    public let reading: ZeroSubReading?
    public init(account: AccountID, label: String?, home: String?, managed: Bool, reading: ZeroSubReading?) {
        self.account = account; self.label = label; self.home = home; self.managed = managed; self.reading = reading
    }
}

public struct ZeroSubData: Sendable {
    /// In `state.json` order; Claude and Codex accounts only.
    public let accounts: [ZeroSubAccount]
    public init(accounts: [ZeroSubAccount] = []) { self.accounts = accounts }

    /// Claude config dirs match regardless of a trailing slash or `.` components.
    public func account(for id: AccountID) -> ZeroSubAccount? {
        let key = Self.normalized(id)
        return accounts.first { Self.normalized($0.account) == key }
    }

    /// ZeroSub labels as default names of the discovered Claude accounts; ZeroSub Claude accounts that were not
    /// discovered are appended.
    public func labeling(_ discovered: [ClaudeAccount]) -> [ClaudeAccount] {
        var result = discovered.map { account in
            ClaudeAccount(configDir: account.configDir, name: self.account(for: account.id)?.label ?? account.name)
        }
        let known = Set(discovered.map { Self.normalized($0.id) })
        for zs in accounts where zs.account.provider == .claude && !known.contains(Self.normalized(zs.account)) {
            result.append(ClaudeAccount(configDir: zs.account.key, name: zs.label ?? URL(fileURLWithPath: zs.account.key).lastPathComponent))
        }
        return result
    }

    static func normalized(_ id: AccountID) -> AccountID {
        guard id.provider == .claude else { return id }
        return AccountID(provider: .claude, key: URL(fileURLWithPath: id.key).standardizedFileURL.path)
    }
}

/// Read-only access to `~/.paseo/zerosub/{usage,state}.json`. Only `accounts[].{id,family,label,home,kind}`
/// is read from `state.json`. Missing or unreadable files simply yield no data.
public struct ZeroSubUsageReader: Sendable {
    private let paseoHome: URL
    private let home: URL

    public init(paseoHome: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".paseo"),
                home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.paseoHome = paseoHome; self.home = home
    }

    public func read() -> ZeroSubData {
        let dir = paseoHome.appendingPathComponent("zerosub")
        let state = Self.json(dir.appendingPathComponent("state.json"))
        let usage = Self.json(dir.appendingPathComponent("usage.json")) ?? [:]
        let raw = state?["accounts"] as? [[String: Any]] ?? []
        let accounts: [ZeroSubAccount] = raw.compactMap { entry in
            guard let id = entry["id"] as? String, let family = entry["family"] as? String else { return nil }
            let home = (entry["home"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let account: AccountID
            switch family {
            case "claude":
                let dir = home ?? self.home.appendingPathComponent(".claude").path
                account = AccountID(provider: .claude, key: URL(fileURLWithPath: dir).standardizedFileURL.path)
            case "codex":
                account = AccountID(provider: .codex, key: home == nil ? "codex" : id)
            default:
                return nil
            }
            return ZeroSubAccount(account: account, label: entry["label"] as? String, home: home,
                                  managed: (entry["kind"] as? String) == "managed",
                                  reading: (usage[id] as? [String: Any]).flatMap(Self.reading))
        }
        return ZeroSubData(accounts: accounts)
    }

    private static func json(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func reading(_ obj: [String: Any]) -> ZeroSubReading? {
        guard let fetchedAt = (obj["fetchedAt"] as? String).flatMap(parseDate) else { return nil }
        let windows: [LimitWindow] = (obj["windows"] as? [[String: Any]] ?? []).compactMap { w in
            guard let id = w["id"] as? String, let used = (w["usedPercent"] as? NSNumber)?.doubleValue else { return nil }
            let spec: (name: String, minutes: Int)
            switch id {
            case "five_hour", "primary": spec = ("5h", 300)
            case "seven_day", "secondary": spec = ("Woche", 10080)
            default: return nil
            }
            return LimitWindow(name: spec.name, minutes: spec.minutes, usedPercent: used,
                               resetsAt: (w["resetsAt"] as? String).flatMap(parseDate))
        }
        let error = (obj["error"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return ZeroSubReading(fetchedAt: fetchedAt, error: error, windows: windows)
    }

    private static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        return ISO8601DateFormatter().date(from: s)
    }
}
