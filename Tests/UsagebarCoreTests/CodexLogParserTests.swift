import Testing
import Foundation
@testable import UsagebarCore

struct CodexLogParserTests {
    private func fixtureLines() throws -> [Data] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/codex-session.jsonl")
        let text = try String(contentsOf: url, encoding: .utf8)
        return text.split(separator: "\n").map { Data($0.utf8) }
    }

    private func tokenCount(total: Int, input: Int, cached: Int, output: Int) -> Data {
        Data(#"{"timestamp":"2026-12-10T17:45:53.234Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"cache_write_input_tokens":0,"output_tokens":\#(output),"total_tokens":\#(total)}}}}"#.utf8)
    }

    @Test func fixtureYieldsDeltaEvents() throws {
        var parser = CodexSessionParser(sessionID: "s1")
        let lines = try fixtureLines()
        #expect(parser.consume(line: lines[0]).event == nil)
        #expect(parser.consume(line: lines[1]).event == nil)
        let first = try #require(parser.consume(line: lines[2]).event)
        #expect(first.id == "s1:78463")
        #expect(first.provider == .codex)
        #expect(first.model == "gpt-6.2-sol")
        #expect(first.tokens == TokenUsage(input: 78374 - 14976, output: 89, cacheWrite: 0, cacheRead: 14976))
        let second = try #require(parser.consume(line: lines[3]).event)
        #expect(second.id == "s1:161393")
        #expect(second.tokens == TokenUsage(input: 82758 - 78208, output: 172, cacheWrite: 0, cacheRead: 78208))
    }

    @Test func repeatedTotalYieldsNoEvent() throws {
        var parser = CodexSessionParser(sessionID: "s1")
        let lines = try fixtureLines()
        _ = parser.consume(line: lines[2])
        _ = parser.consume(line: lines[3])
        #expect(parser.consume(line: lines[4]).event == nil)
    }

    @Test func nullInfoYieldsOnlyLimits() throws {
        var parser = CodexSessionParser(sessionID: "s1")
        let result = parser.consume(line: try fixtureLines()[5])
        #expect(result.event == nil)
        #expect(result.limits?.windows.count == 2)
    }

    @Test func totalsHundredThenTwoFifty() {
        var parser = CodexSessionParser(sessionID: "s")
        let a = parser.consume(line: tokenCount(total: 100, input: 60, cached: 0, output: 40)).event
        let b = parser.consume(line: tokenCount(total: 250, input: 150, cached: 0, output: 100)).event
        #expect((a?.tokens.input ?? 0) + (a?.tokens.output ?? 0) == 100)
        #expect((b?.tokens.input ?? 0) + (b?.tokens.output ?? 0) == 150)
    }

    @Test func cachedShareIsRemovedFromInput() {
        var parser = CodexSessionParser(sessionID: "s")
        let e = parser.consume(line: tokenCount(total: 110, input: 100, cached: 70, output: 10)).event
        #expect(e?.tokens == TokenUsage(input: 30, output: 10, cacheWrite: 0, cacheRead: 70))
    }

    @Test func rateLimitsBecomeTwoWindows() throws {
        var parser = CodexSessionParser(sessionID: "s1")
        let snapshot = try #require(parser.consume(line: fixtureLines()[2]).limits)
        #expect(snapshot.account == AccountID(provider: .codex, key: "codex"))
        #expect(snapshot.stale == false)
        #expect(snapshot.windows == [
            LimitWindow(name: "5h", minutes: 300, usedPercent: 5.0, resetsAt: Date(timeIntervalSince1970: 1796942669)),
            LimitWindow(name: "Woche", minutes: 10080, usedPercent: 95.0, resetsAt: Date(timeIntervalSince1970: 1797413804)),
        ])
    }

    @Test func brokenJSONYieldsNothing() {
        var parser = CodexSessionParser(sessionID: "s")
        let r = parser.consume(line: Data("{nope".utf8))
        #expect(r.event == nil && r.limits == nil)
    }

    @Test func effectivePercentIsZeroAfterReset() {
        let now = Date()
        let past = LimitWindow(name: "5h", minutes: 300, usedPercent: 42, resetsAt: now.addingTimeInterval(-86400))
        let future = LimitWindow(name: "5h", minutes: 300, usedPercent: 42, resetsAt: now.addingTimeInterval(86400))
        #expect(past.effectivePercent(now: now) == 0)
        #expect(future.effectivePercent(now: now) == 42)
    }
}
