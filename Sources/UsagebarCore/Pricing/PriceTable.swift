import Foundation

/// USD per 1M tokens. `input` is non-cached input, `cacheWrite` the 5-minute cache write price.
/// 1-hour cache writes are billed at 2× `input` (see `PriceTable.cost`).
public struct ModelPrice: Codable, Sendable {
    public let input: Double
    public let output: Double
    public let cacheWrite: Double
    public let cacheRead: Double
    public init(input: Double, output: Double, cacheWrite: Double, cacheRead: Double) {
        self.input = input; self.output = output; self.cacheWrite = cacheWrite; self.cacheRead = cacheRead
    }
}

public struct PriceTable: Sendable {
    private struct File: Decodable {
        let asOf: String?
        let models: [String: ModelPrice]
    }

    public let asOf: String?
    private let models: [String: ModelPrice]

    public static func bundled() throws -> PriceTable {
        guard let url = Bundle.module.url(forResource: "prices", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try PriceTable(json: Data(contentsOf: url))
    }

    public init(json: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: json)
        self.asOf = file.asOf
        self.models = file.models
    }

    /// Exact match, otherwise the longest family prefix match.
    public func price(for model: String) -> ModelPrice? {
        if let exact = models[model] { return exact }
        var best: (key: String, price: ModelPrice)?
        for (key, price) in models where model.hasPrefix(key) {
            if best == nil || key.count > best!.key.count { best = (key, price) }
        }
        return best?.price
    }

    /// nil = unpriced. 1-hour cache writes cost 2× input (only Claude reports them).
    public func cost(_ t: TokenUsage, model: String) -> Double? {
        guard let p = price(for: model) else { return nil }
        let m = 1_000_000.0
        return (Double(t.input) * p.input + Double(t.output) * p.output
            + Double(t.cacheWrite) * p.cacheWrite + Double(t.cacheRead) * p.cacheRead
            + Double(t.cacheWrite1h) * p.input * 2) / m
    }
}
