import Testing
import Foundation
@testable import UsagebarCore

struct ClaudeLogParserTests {
    private func fixtureLines() throws -> [Data] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/claude-session.jsonl")
        let text = try String(contentsOf: url, encoding: .utf8)
        return text.split(separator: "\n").map { Data($0.utf8) }
    }

    @Test func parsesAssistantLine() throws {
        let event = try #require(ClaudeLogParser.parse(line: fixtureLines()[1]))
        #expect(event.id == "msg_011Ci8tumqxK9xNcwH8EQ5ns:req_011CiTESTPLACEHOLDER")
        #expect(event.provider == .claude)
        #expect(event.model == "claude-opus-5-5")
        #expect(event.tokens == TokenUsage(input: 2, output: 324, cacheWrite: 73244, cacheRead: 10878))
        let expected = ISO8601DateFormatter()
        expected.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = try #require(expected.date(from: "2026-12-18T08:43:45.123Z"))
        #expect(abs(event.timestamp.timeIntervalSince(date)) < 0.001)
    }

    @Test func userLineIsNil() throws {
        #expect(try ClaudeLogParser.parse(line: fixtureLines()[0]) == nil)
    }

    @Test func brokenJSONIsNil() {
        #expect(ClaudeLogParser.parse(line: Data("{not json".utf8)) == nil)
    }

    @Test func syntheticModelIsNil() throws {
        #expect(try ClaudeLogParser.parse(line: fixtureLines()[2]) == nil)
    }

    @Test func missingTokenFieldsDefaultToZero() {
        let line = #"{"type":"assistant","requestId":"r","timestamp":"2026-12-18T08:43:45.123Z","message":{"id":"m","model":"claude-x","usage":{"output_tokens":5}}}"#
        let event = ClaudeLogParser.parse(line: Data(line.utf8))
        #expect(event?.tokens == TokenUsage(input: 0, output: 5, cacheWrite: 0, cacheRead: 0))
    }

    @Test func splitsOneHourCacheWritesFromFiveMinuteWrites() throws {
        let line = #"{"type":"assistant","requestId":"r","timestamp":"2026-12-18T08:43:45.123Z","message":{"id":"m","model":"claude-x","usage":{"input_tokens":1,"output_tokens":2,"cache_creation_input_tokens":400,"cache_read_input_tokens":3,"cache_creation":{"ephemeral_5m_input_tokens":100,"ephemeral_1h_input_tokens":300}}}}"#
        let event = try #require(ClaudeLogParser.parse(line: Data(line.utf8)))
        #expect(event.tokens == TokenUsage(input: 1, output: 2, cacheWrite: 100, cacheRead: 3, cacheWrite1h: 300))
    }

    @Test func fiveMinuteCacheWritesNeverNegative() throws {
        let line = #"{"type":"assistant","requestId":"r","timestamp":"2026-12-18T08:43:45.123Z","message":{"id":"m","model":"claude-x","usage":{"cache_creation_input_tokens":10,"cache_creation":{"ephemeral_1h_input_tokens":30}}}}"#
        let event = try #require(ClaudeLogParser.parse(line: Data(line.utf8)))
        #expect(event.tokens.cacheWrite == 0)
        #expect(event.tokens.cacheWrite1h == 30)
    }

    @Test func usagePreFilterMatchesOnlyTheQuotedKey() throws {
        #expect(ClaudeLogParser.mentionsUsage(Data(#"{"a":1,"usage":{}}"#.utf8)))
        #expect(!ClaudeLogParser.mentionsUsage(Data(#"{"text":"usage stats"}"#.utf8)))
        #expect(!ClaudeLogParser.mentionsUsage(Data()))
        #expect(try ClaudeLogParser.mentionsUsage(fixtureLines()[1]))
    }
}
