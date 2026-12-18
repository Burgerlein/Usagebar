import Foundation

/// The user-imported price table (if any) takes precedence over the bundled one.
public enum PriceStore {
    /// Custom file if present and valid, else the bundled table.
    /// Throws only if the bundled table cannot be read (packaging problem).
    public static func load(customURL: URL) throws -> PriceTable {
        if let data = try? Data(contentsOf: customURL), let table = try? PriceTable(json: data) {
            return table
        }
        return try PriceTable.bundled()
    }

    /// Validates `source` before writing; on invalid JSON throws and leaves an existing custom file untouched.
    public static func importFile(_ source: URL, to customURL: URL) throws -> PriceTable {
        let data = try Data(contentsOf: source)
        let table = try PriceTable(json: data)
        try FileManager.default.createDirectory(at: customURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: customURL, options: .atomic)
        return table
    }
}
