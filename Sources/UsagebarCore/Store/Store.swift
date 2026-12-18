import Foundation
import GRDB

public struct FileOffset: Equatable, Sendable {
    public let offset: Int64
    public let size: Int64
    public let mtime: Date
    public init(offset: Int64, size: Int64, mtime: Date) {
        self.offset = offset; self.size = size; self.mtime = mtime
    }
}

/// Local SQLite store for usage events, limit snapshots and per-file read offsets.
/// Dates are persisted as `timeIntervalSince1970` doubles.
public final class Store: Sendable {
    private let db: DatabaseQueue

    public init(path: String) throws {
        db = path == ":memory:" ? try DatabaseQueue() : try DatabaseQueue(path: path)
        try Self.migrator.migrate(db)
    }

    private static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()
        m.registerMigration("v1") { db in
            try db.create(table: "usage_event") { t in
                t.primaryKey("id", .text)
                t.column("provider", .text).notNull()
                t.column("model", .text).notNull()
                t.column("ts", .double).notNull()
                t.column("input", .integer).notNull()
                t.column("output", .integer).notNull()
                t.column("cache_write", .integer).notNull()
                t.column("cache_read", .integer).notNull()
                t.column("cache_write_1h", .integer).notNull().defaults(to: 0)
            }
            try db.create(index: "usage_event_ts", on: "usage_event", columns: ["ts"])
            try db.create(table: "limit_snapshot") { t in
                t.column("account_provider", .text).notNull()
                t.column("account_key", .text).notNull()
                t.column("taken_at", .double).notNull()
                t.column("windows_json", .blob).notNull()
                t.column("stale", .boolean).notNull()
            }
            try db.create(index: "limit_snapshot_account", on: "limit_snapshot",
                          columns: ["account_provider", "account_key", "taken_at"])
            try db.create(table: "file_offset") { t in
                t.primaryKey("path", .text)
                t.column("offset", .integer).notNull()
                t.column("size", .integer).notNull()
                t.column("mtime", .double).notNull()
            }
        }
        return m
    }

    // MARK: Events

    /// Returns the number of genuinely new rows. A known ID keeps the maximum of each token count:
    /// Claude streams the same message several times and only the last copy carries the final output count.
    @discardableResult
    public func insert(_ events: [UsageEvent]) throws -> Int {
        try db.write { db in
            let exists = try db.cachedStatement(sql: "SELECT 1 FROM usage_event WHERE id = ?")
            let upsert = try db.cachedStatement(sql: """
                INSERT INTO usage_event
                    (id, provider, model, ts, input, output, cache_write, cache_read, cache_write_1h)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    input = max(input, excluded.input),
                    output = max(output, excluded.output),
                    cache_write = max(cache_write, excluded.cache_write),
                    cache_read = max(cache_read, excluded.cache_read),
                    cache_write_1h = max(cache_write_1h, excluded.cache_write_1h)
                """)
            var inserted = 0
            for e in events {
                if try Bool.fetchOne(exists, arguments: [e.id]) == nil { inserted += 1 }
                try upsert.execute(arguments: [e.id, e.provider.rawValue, e.model, e.timestamp.timeIntervalSince1970,
                                               e.tokens.input, e.tokens.output, e.tokens.cacheWrite, e.tokens.cacheRead,
                                               e.tokens.cacheWrite1h])
            }
            return inserted
        }
    }

    /// Half-open range `[from, to)`, ordered by timestamp.
    public func events(from: Date, to: Date) throws -> [UsageEvent] {
        try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM usage_event WHERE ts >= ? AND ts < ? ORDER BY ts, id
                """, arguments: [from.timeIntervalSince1970, to.timeIntervalSince1970]).compactMap { row in
                guard let provider = Provider(rawValue: row["provider"]) else { return nil }
                return UsageEvent(
                    id: row["id"], provider: provider, model: row["model"],
                    timestamp: Date(timeIntervalSince1970: row["ts"]),
                    tokens: TokenUsage(input: row["input"], output: row["output"],
                                       cacheWrite: row["cache_write"], cacheRead: row["cache_read"],
                                       cacheWrite1h: row["cache_write_1h"]))
            }
        }
    }

    public func earliestEventDate() throws -> Date? {
        try db.read { db in
            try Double.fetchOne(db, sql: "SELECT MIN(ts) FROM usage_event").map(Date.init(timeIntervalSince1970:))
        }
    }

    // MARK: Snapshots

    public func insert(_ snapshot: LimitSnapshot) throws {
        let json = try JSONEncoder().encode(snapshot.windows)
        try db.write { db in
            try db.execute(sql: """
                INSERT INTO limit_snapshot (account_provider, account_key, taken_at, windows_json, stale)
                VALUES (?, ?, ?, ?, ?)
                """, arguments: [snapshot.account.provider.rawValue, snapshot.account.key,
                                 snapshot.takenAt.timeIntervalSince1970, json, snapshot.stale])
        }
    }

    /// Closed range `[from, to]`, ordered by `takenAt`.
    public func snapshots(account: AccountID, from: Date, to: Date) throws -> [LimitSnapshot] {
        try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM limit_snapshot
                WHERE account_provider = ? AND account_key = ? AND taken_at >= ? AND taken_at <= ?
                ORDER BY taken_at, rowid
                """, arguments: [account.provider.rawValue, account.key,
                                 from.timeIntervalSince1970, to.timeIntervalSince1970])
                .map { try Self.snapshot(from: $0, account: account) }
        }
    }

    public func latestSnapshot(account: AccountID) throws -> LimitSnapshot? {
        try db.read { db in
            try Row.fetchOne(db, sql: """
                SELECT * FROM limit_snapshot WHERE account_provider = ? AND account_key = ?
                ORDER BY taken_at DESC, rowid DESC LIMIT 1
                """, arguments: [account.provider.rawValue, account.key])
                .map { try Self.snapshot(from: $0, account: account) }
        }
    }

    /// All accounts that have at least one snapshot.
    public func snapshotAccounts() throws -> [AccountID] {
        try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT DISTINCT account_provider, account_key FROM limit_snapshot
                ORDER BY account_provider, account_key
                """).compactMap { row in
                guard let provider = Provider(rawValue: row["account_provider"]) else { return nil }
                return AccountID(provider: provider, key: row["account_key"])
            }
        }
    }

    private static func snapshot(from row: Row, account: AccountID) throws -> LimitSnapshot {
        let json: Data = row["windows_json"]
        return LimitSnapshot(account: account,
                             takenAt: Date(timeIntervalSince1970: row["taken_at"]),
                             windows: try JSONDecoder().decode([LimitWindow].self, from: json),
                             stale: row["stale"])
    }

    // MARK: File offsets

    public func offset(for file: String) throws -> FileOffset? {
        try db.read { db in
            try Row.fetchOne(db, sql: "SELECT offset, size, mtime FROM file_offset WHERE path = ?",
                             arguments: [file])
                .map { FileOffset(offset: $0["offset"], size: $0["size"],
                                  mtime: Date(timeIntervalSince1970: $0["mtime"])) }
        }
    }

    public func setOffset(_ o: FileOffset, for file: String) throws {
        try db.write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO file_offset (path, offset, size, mtime) VALUES (?, ?, ?, ?)",
                           arguments: [file, o.offset, o.size, o.mtime.timeIntervalSince1970])
        }
    }
}
