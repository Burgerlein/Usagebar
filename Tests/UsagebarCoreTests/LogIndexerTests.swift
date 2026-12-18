import Testing
import Foundation
@testable import UsagebarCore

struct LogIndexerTests {
    private func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("usagebar-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func claudeLine(_ n: Int) -> String {
        #"{"type":"assistant","requestId":"req_\#(n)","timestamp":"2026-12-18T08:43:38.966Z","message":{"id":"msg_\#(n)","model":"claude-opus-5-5","usage":{"input_tokens":1,"output_tokens":2,"cache_creation_input_tokens":3,"cache_read_input_tokens":4}}}"#
    }

    private func codexLine(total: Int, at ts: String, limit: Double) -> String {
        #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\#(total),"cached_input_tokens":0,"cache_write_input_tokens":0,"output_tokens":0,"total_tokens":\#(total)}},"rate_limits":{"primary":{"used_percent":\#(limit),"window_minutes":300,"resets_at":1796942669}}}}"#
    }

    private func append(_ text: String, to url: URL) throws {
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            try h.seekToEnd()
            try h.write(contentsOf: Data(text.utf8))
        } else {
            try Data(text.utf8).write(to: url)
        }
    }

    private func make(_ root: URL, kinds: LogSource.Kind = .claude) throws -> (Store, LogIndexer) {
        let store = try Store(path: ":memory:")
        return (store, LogIndexer(store: store, sources: [LogSource(root: root, kind: kinds)]))
    }

    @Test func secondRunWithoutChangesFindsNothing() async throws {
        let dir = try tempDir()
        try append(claudeLine(1) + "\n" + claudeLine(2) + "\n", to: dir.appendingPathComponent("a.jsonl"))
        let (_, indexer) = try make(dir)
        #expect(try await indexer.run() == 2)
        #expect(try await indexer.run() == 0)
    }

    @Test func appendedLineCountsExactlyOnce() async throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("a.jsonl")
        try append(claudeLine(1) + "\n", to: file)
        let (_, indexer) = try make(dir)
        #expect(try await indexer.run() == 1)
        try append(claudeLine(2) + "\n", to: file)
        #expect(try await indexer.run() == 1)
        #expect(try await indexer.run() == 0)
    }

    @Test func unterminatedLastLineWaitsForNewline() async throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("a.jsonl")
        try append(claudeLine(1) + "\n" + claudeLine(2), to: file)
        let (store, indexer) = try make(dir)
        #expect(try await indexer.run() == 1)
        let stored = try store.offset(for: file.resolvingSymlinksInPath().path)
        #expect(stored?.offset == Int64(claudeLine(1).utf8.count + 1))
        try append("\n", to: file)
        #expect(try await indexer.run() == 1)
        #expect(try await indexer.run() == 0)
    }

    @Test func truncatedFileIsReadFromStart() async throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("a.jsonl")
        try append(claudeLine(1) + "\n" + claudeLine(2) + "\n", to: file)
        let (_, indexer) = try make(dir)
        #expect(try await indexer.run() == 2)
        try Data((claudeLine(3) + "\n").utf8).write(to: file)
        #expect(try await indexer.run() == 1)
    }

    @Test func symlinkedDirectoryIndexedOnce() async throws {
        let real = try tempDir()
        try append(claudeLine(1) + "\n", to: real.appendingPathComponent("a.jsonl"))
        let holder = try tempDir()
        let link = holder.appendingPathComponent("projects")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let store = try Store(path: ":memory:")
        let indexer = LogIndexer(store: store, sources: [
            LogSource(root: real, kind: .claude), LogSource(root: link, kind: .claude)])
        #expect(try await indexer.run() == 1)
        #expect(try await indexer.run() == 0)
    }

    @Test func sourcesWithSameResolvedRootAreWalkedOnce() throws {
        let real = try tempDir()
        let holder = try tempDir()
        let link = holder.appendingPathComponent("projects")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let other = try tempDir()
        let unique = LogIndexer.uniqueSources([
            LogSource(root: real, kind: .claude),
            LogSource(root: link, kind: .claude),
            LogSource(root: real.appendingPathComponent("."), kind: .claude),
            LogSource(root: other, kind: .codex),
        ])
        #expect(unique.map(\.root.lastPathComponent) == [real.lastPathComponent, other.lastPathComponent])
    }

    @Test func codexFileIsReReadAndSnapshotsStoredOnce() async throws {
        let dir = try tempDir()
        let day = dir.appendingPathComponent("2026/12/10")
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        let file = day.appendingPathComponent("rollout-2026-12-10T17-45-49-abc.jsonl")
        try append(codexLine(total: 100, at: "2026-12-10T17:45:53.000Z", limit: 5) + "\n", to: file)
        let (store, indexer) = try make(dir, kinds: .codex)
        #expect(try await indexer.run() == 1)
        try append(codexLine(total: 250, at: "2026-12-10T17:46:53.000Z", limit: 6) + "\n", to: file)
        #expect(try await indexer.run() == 1)
        #expect(try await indexer.run() == 0)
        let acct = AccountID(provider: .codex, key: "codex")
        let snaps = try store.snapshots(account: acct, from: Date(timeIntervalSince1970: 0),
                                        to: Date(timeIntervalSince1970: 4_000_000_000))
        #expect(snaps.count == 2)
        #expect(snaps.last?.windows.first?.usedPercent == 6)
    }

    @Test func codexSourceWithoutLimitsStoresEventsButNoSnapshots() async throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("rollout-2026-12-10T17-45-49-xyz.jsonl")
        try append(codexLine(total: 100, at: "2026-12-10T17:45:53.000Z", limit: 5) + "\n", to: file)
        let store = try Store(path: ":memory:")
        let indexer = LogIndexer(store: store, sources: [LogSource(root: dir, kind: .codex, readsLimits: false)])
        #expect(try await indexer.run() == 1)
        #expect(try store.latestSnapshot(account: AccountID(provider: .codex, key: "codex")) == nil)
    }
}
