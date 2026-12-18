import Foundation

public enum Provider: String, Codable, Sendable { case claude, codex, gemini }

/// claude: config-dir path, codex: "codex", gemini: "antigravity"
public struct AccountID: Hashable, Codable, Sendable {
    public let provider: Provider
    public let key: String
    public init(provider: Provider, key: String) { self.provider = provider; self.key = key }
}

/// `input` = NOT cached input. `cacheWrite` = 5-minute cache writes, `cacheWrite1h` = 1-hour cache writes
/// (Claude only; billed at 2× input instead of 1.25×).
public struct TokenUsage: Equatable, Codable, Sendable {
    public var input: Int
    public var output: Int
    public var cacheWrite: Int
    public var cacheRead: Int
    public var cacheWrite1h: Int
    public init(input: Int, output: Int, cacheWrite: Int, cacheRead: Int, cacheWrite1h: Int = 0) {
        self.input = input; self.output = output; self.cacheWrite = cacheWrite; self.cacheRead = cacheRead
        self.cacheWrite1h = cacheWrite1h
    }
}

public struct UsageEvent: Equatable, Sendable {
    public let id: String
    public let provider: Provider
    public let model: String
    public let timestamp: Date
    public let tokens: TokenUsage
    public init(id: String, provider: Provider, model: String, timestamp: Date, tokens: TokenUsage) {
        self.id = id; self.provider = provider; self.model = model; self.timestamp = timestamp; self.tokens = tokens
    }
}

public struct LimitWindow: Equatable, Codable, Sendable {
    public let name: String
    public let minutes: Int
    public let usedPercent: Double
    public let resetsAt: Date?
    public init(name: String, minutes: Int, usedPercent: Double, resetsAt: Date?) {
        self.name = name; self.minutes = minutes; self.usedPercent = usedPercent; self.resetsAt = resetsAt
    }

    /// 0 once the window has reset (`resetsAt` in the past); the logged percent is stale then.
    public func effectivePercent(now: Date) -> Double {
        if let resetsAt, resetsAt < now { return 0 }
        return usedPercent
    }
}

public struct LimitSnapshot: Equatable, Sendable {
    public let account: AccountID
    public let takenAt: Date
    public let windows: [LimitWindow]
    public let stale: Bool
    public init(account: AccountID, takenAt: Date, windows: [LimitWindow], stale: Bool) {
        self.account = account; self.takenAt = takenAt; self.windows = windows; self.stale = stale
    }
}
