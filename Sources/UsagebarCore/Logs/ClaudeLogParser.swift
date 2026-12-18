import Foundation

/// Parses one JSONL line of a Claude Code session log into a `UsageEvent`.
/// Streaming writes the same message several times; callers dedupe by `UsageEvent.id`.
public enum ClaudeLogParser {
    private struct Line: Decodable {
        struct Message: Decodable {
            struct Usage: Decodable {
                let input_tokens: Int?
                let output_tokens: Int?
                let cache_creation_input_tokens: Int?
                let cache_read_input_tokens: Int?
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
        return UsageEvent(
            id: "\(messageID):\(requestID)",
            provider: .claude,
            model: model,
            timestamp: date,
            tokens: TokenUsage(
                input: usage.input_tokens ?? 0,
                output: usage.output_tokens ?? 0,
                cacheWrite: usage.cache_creation_input_tokens ?? 0,
                cacheRead: usage.cache_read_input_tokens ?? 0
            )
        )
    }

    private static func parseDate(_ string: String) -> Date? {
        let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return (try? withFraction.parse(string)) ?? (try? Date.ISO8601FormatStyle().parse(string))
    }
}
