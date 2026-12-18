import Foundation

/// Stateful per-file parser for Codex CLI session JSONL logs.
/// `total_token_usage` is cumulative per session, so events are the delta to the previous total.
public struct CodexSessionParser {
    private struct Line: Decodable {
        struct Payload: Decodable {
            struct Info: Decodable {
                struct Total: Decodable {
                    let input_tokens: Int?
                    let cached_input_tokens: Int?
                    let cache_write_input_tokens: Int?
                    let output_tokens: Int?
                    let total_tokens: Int?
                }
                let total_token_usage: Total?
            }
            struct RateLimits: Decodable {
                struct Window: Decodable {
                    let used_percent: Double?
                    let window_minutes: Int?
                    let resets_at: Double?
                }
                let primary: Window?
                let secondary: Window?
            }
            let type: String?
            let model: String?
            let info: Info?
            let rate_limits: RateLimits?
        }
        let timestamp: String?
        let type: String?
        let payload: Payload?
    }

    private static let decoder = JSONDecoder()
    private static let account = AccountID(provider: .codex, key: "codex")

    private let sessionID: String
    private var model = "unknown"
    private var previous = Line.Payload.Info.Total(
        input_tokens: 0, cached_input_tokens: 0, cache_write_input_tokens: 0, output_tokens: 0, total_tokens: 0)

    public init(sessionID: String) { self.sessionID = sessionID }

    public mutating func consume(line: Data) -> (event: UsageEvent?, limits: LimitSnapshot?) {
        guard let decoded = try? Self.decoder.decode(Line.self, from: line),
              let payload = decoded.payload else { return (nil, nil) }
        if decoded.type == "turn_context" {
            if let model = payload.model { self.model = model }
            return (nil, nil)
        }
        guard decoded.type == "event_msg", payload.type == "token_count",
              let timestamp = decoded.timestamp, let date = Self.parseDate(timestamp)
        else { return (nil, nil) }
        return (event(from: payload.info?.total_token_usage, at: date), Self.snapshot(from: payload.rate_limits, at: date))
    }

    private mutating func event(from total: Line.Payload.Info.Total?, at date: Date) -> UsageEvent? {
        guard let total, let totalTokens = total.total_tokens else { return nil }
        let before = previous
        guard totalTokens != before.total_tokens else { return nil }
        // A lower total means the counter restarted: count everything from zero.
        let base = totalTokens < (before.total_tokens ?? 0) ? nil : before
        previous = total
        let cached = max(0, (total.cached_input_tokens ?? 0) - (base?.cached_input_tokens ?? 0))
        let input = (total.input_tokens ?? 0) - (base?.input_tokens ?? 0)
        return UsageEvent(
            id: "\(sessionID):\(totalTokens)",
            provider: .codex,
            model: model,
            timestamp: date,
            tokens: TokenUsage(
                input: max(0, input - cached),
                output: max(0, (total.output_tokens ?? 0) - (base?.output_tokens ?? 0)),
                cacheWrite: max(0, (total.cache_write_input_tokens ?? 0) - (base?.cache_write_input_tokens ?? 0)),
                cacheRead: cached
            )
        )
    }

    private static func snapshot(from limits: Line.Payload.RateLimits?, at date: Date) -> LimitSnapshot? {
        guard let limits else { return nil }
        let windows = [window("5h", limits.primary), window("Woche", limits.secondary)].compactMap { $0 }
        guard !windows.isEmpty else { return nil }
        return LimitSnapshot(account: account, takenAt: date, windows: windows, stale: false)
    }

    private static func window(_ name: String, _ raw: Line.Payload.RateLimits.Window?) -> LimitWindow? {
        guard let raw, let minutes = raw.window_minutes, let used = raw.used_percent else { return nil }
        return LimitWindow(name: name, minutes: minutes, usedPercent: used,
                           resetsAt: raw.resets_at.map { Date(timeIntervalSince1970: $0) })
    }

    private static func parseDate(_ string: String) -> Date? {
        let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return (try? withFraction.parse(string)) ?? (try? Date.ISO8601FormatStyle().parse(string))
    }
}
