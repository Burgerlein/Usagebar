import Foundation
import Testing
@testable import UsagebarCore

private let testJSON = """
{"asOf": "2026-12-18", "models": {"m-1": {"input": 3, "output": 15, "cacheWrite": 3.75, "cacheRead": 0.3}}}
""".data(using: .utf8)!

@Suite struct PriceTableTests {
    @Test func inputOnlyCost() throws {
        let t = try PriceTable(json: testJSON)
        let c = t.cost(TokenUsage(input: 1_000_000, output: 0, cacheWrite: 0, cacheRead: 0), model: "m-1")
        #expect(c == 3.0)
    }

    @Test func mixedTokensSumAllFour() throws {
        let t = try PriceTable(json: testJSON)
        let c = try #require(t.cost(TokenUsage(input: 1_000_000, output: 2_000_000, cacheWrite: 1_000_000, cacheRead: 10_000_000), model: "m-1"))
        #expect(abs(c - (3 + 30 + 3.75 + 3.0)) < 1e-9)
    }

    @Test func oneHourCacheWritesCostTwiceInput() throws {
        let t = try PriceTable(json: testJSON)
        let c = try #require(t.cost(TokenUsage(input: 0, output: 0, cacheWrite: 1_000_000, cacheRead: 0,
                                               cacheWrite1h: 1_000_000), model: "m-1"))
        #expect(abs(c - (3.75 + 6.0)) < 1e-9)
    }

    @Test func familyPrefixMatch() throws {
        let t = try PriceTable(json: testJSON)
        #expect(t.price(for: "m-1-20261201") != nil)
    }

    @Test func longestPrefixWins() throws {
        let json = """
        {"asOf":"x","models":{"m":{"input":1,"output":1,"cacheWrite":1,"cacheRead":1},"m-1":{"input":2,"output":2,"cacheWrite":2,"cacheRead":2}}}
        """.data(using: .utf8)!
        let t = try PriceTable(json: json)
        #expect(t.price(for: "m-1-20261201")?.input == 2)
        #expect(t.price(for: "m-1")?.input == 2)
    }

    @Test func unknownModelIsNil() throws {
        let t = try PriceTable(json: testJSON)
        #expect(t.cost(TokenUsage(input: 1, output: 1, cacheWrite: 1, cacheRead: 1), model: "other") == nil)
    }

    @Test func familyPrefixOnlyAcceptsDateSuffix() throws {
        let t = try PriceTable.bundled()
        #expect(t.price(for: "claude-opus-5-6") == nil)
        #expect(t.price(for: "claude-opus-5-20261001")?.input == 5.0)
        #expect(t.price(for: "claude-opus-5-5-20261001")?.input == 4.0)
        #expect(t.price(for: "claude-fable-5-1")?.cacheRead == 0.25)
        #expect(t.price(for: "claude-opus-5-2026100") == nil)
        #expect(t.price(for: "claude-opus-5x") == nil)
    }

    @Test func bundledLoads() throws {
        let t = try PriceTable.bundled()
        #expect(t.price(for: "claude-opus-5-5") != nil)
    }
}

@Suite struct PriceTableForwardCompatTests {
    @Test func unknownTopLevelNotesFieldIsIgnored() throws {
        let json = """
        {"asOf":"x","notes":"floor prices","extra":{"a":1},"models":{"m-1":{"input":3,"output":15,"cacheWrite":3.75,"cacheRead":0.3}}}
        """.data(using: .utf8)!
        let t = try PriceTable(json: json)
        #expect(t.price(for: "m-1")?.input == 3)
    }

    @Test func bundledPricesCarryNotes() throws {
        let url = try #require(Bundle.module.url(forResource: "prices", withExtension: "json"))
        let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        #expect((obj?["notes"] as? String)?.isEmpty == false)
    }
}
