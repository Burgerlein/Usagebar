import Testing
import Foundation
@testable import UsagebarCore

struct LogIndexerSmoke {
    @Test func indexesRealLogs() async throws {
        guard ProcessInfo.processInfo.environment["USAGEBAR_SMOKE"] == "1" else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let db = FileManager.default.temporaryDirectory.appendingPathComponent("usagebar-smoke-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: db) }
        let store = try Store(path: db.path)
        let indexer = LogIndexer(store: store, sources: [
            LogSource(root: home.appendingPathComponent(".claude/projects"), kind: .claude),
            LogSource(root: home.appendingPathComponent(".codex/sessions"), kind: .codex),
        ])
        let clock = ContinuousClock()
        var first = 0
        let t1 = try await clock.measure { first = try await indexer.run() }
        var second = 0
        let t2 = try await clock.measure { second = try await indexer.run() }
        print("SMOKE first run: \(t1), new events: \(first); second run: \(t2), new events: \(second)")
        #expect(first > 0)
        #expect(t2 < .seconds(1))
    }
}
