import Foundation

/// Parses one JSONL line of a Claude Code session log into a `UsageEvent`.
/// Streaming writes the same message several times; callers dedupe by `UsageEvent.id`.
public enum ClaudeLogParser {
    private struct Line: Decodable {
        struct Message: Decodable {
            struct Usage: Decodable {
                struct CacheCreation: Decodable {
                    let ephemeral_1h_input_tokens: Int?
                }
                let input_tokens: Int?
                let output_tokens: Int?
                let cache_creation_input_tokens: Int?
                let cache_read_input_tokens: Int?
                let cache_creation: CacheCreation?
            }
            let id: String?
            let model: String?
            let usage: Usage?
        }
        let type: String?
        let requestId: String?
        let timestamp: String?
        let message: Message?
    }

    private static let decoder = JSONDecoder()

    public static func parse(line: Data) -> UsageEvent? {
        guard let decoded = try? decoder.decode(Line.self, from: line),
              decoded.type == "assistant",
              let message = decoded.message,
              let usage = message.usage,
              let messageID = message.id,
              let requestID = decoded.requestId,
              let model = message.model, model != "<synthetic>",
              let timestamp = decoded.timestamp,
              let date = parseDate(timestamp)
        else { return nil }
        // `cache_creation_input_tokens` is the sum of 5-minute and 1-hour writes; they are priced differently.
        let cacheWrite1h = usage.cache_creation?.ephemeral_1h_input_tokens ?? 0
        let cacheWrite5m = max(0, (usage.cache_creation_input_tokens ?? 0) - cacheWrite1h)
        return UsageEvent(
            id: "\(messageID):\(requestID)",
            provider: .claude,
            model: model,
            timestamp: date,
            tokens: TokenUsage(
                input: usage.input_tokens ?? 0,
                output: usage.output_tokens ?? 0,
                cacheWrite: cacheWrite5m,
                cacheRead: usage.cache_read_input_tokens ?? 0,
                cacheWrite1h: cacheWrite1h
            )
        )
    }

    private static func parseDate(_ string: String) -> Date? {
        let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return (try? withFraction.parse(string)) ?? (try? Date.ISO8601FormatStyle().parse(string))
    }
}
