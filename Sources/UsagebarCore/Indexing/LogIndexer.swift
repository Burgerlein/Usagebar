import Foundation

public struct LogSource: Sendable {
    public enum Kind: Sendable { case claude, codex }
    public let root: URL
    public let kind: Kind
    /// Codex only: store the logged rate limits as snapshots of the main Codex account. False for the sessions
    /// of further Codex logins (their limits come from ZeroSub); their dollars still count as Codex.
    public let readsLimits: Bool
    public init(root: URL, kind: Kind, readsLimits: Bool = true) {
        self.root = root; self.kind = kind; self.readsLimits = readsLimits
    }
}

/// Walks Claude Code and Codex JSONL logs, reads only new bytes and writes events/snapshots into the `Store`.
public actor LogIndexer {
    private struct Candidate {
        let url: URL
        let path: String
        let kind: LogSource.Kind
        let readsLimits: Bool
        let size: Int64
        let mtime: Date
    }

    private let store: Store
    private let sources: [LogSource]

    public init(store: Store, sources: [LogSource]) {
        self.store = store
        self.sources = Self.uniqueSources(sources)
    }

    /// First source per resolved root: `~/.claude/projects` is both the default root and the default
    /// account's config dir, and walking it twice per cycle is pure overhead.
    static func uniqueSources(_ sources: [LogSource]) -> [LogSource] {
        var seen = Set<String>()
        return sources.filter { seen.insert($0.root.resolvingSymlinksInPath().standardizedFileURL.path).inserted }
    }

    /// Indexes all sources once. Returns the number of newly stored events.
    public func run() async throws -> Int {
        var inserted = 0
        var newestSnapshot = try store.latestSnapshot(account: AccountID(provider: .codex, key: "codex"))?.takenAt
        for file in candidates() {
            let stored = try store.offset(for: file.path)
            if let stored, stored.size == file.size, unchanged(stored.mtime, file.mtime) { continue }
            switch file.kind {
            case .claude:
                inserted += try indexClaude(file, stored: stored)
            case .codex:
                inserted += try indexCodex(file, newestSnapshot: &newestSnapshot)
            }
        }
        return inserted
    }

    /// mtimes round-trip through a `timeIntervalSince1970` double in the store, so compare with a tolerance.
    private func unchanged(_ stored: Date, _ current: Date) -> Bool {
        abs(stored.timeIntervalSince(current)) < 0.001
    }

    // MARK: Discovery

    /// Regular `*.jsonl` files below all roots, deduplicated by resolved path, in ascending path order.
    private func candidates() -> [Candidate] {
        var seen = Set<String>()
        var result: [Candidate] = []
        let fm = FileManager.default
        for source in sources {
            let root = source.root.resolvingSymlinksInPath()
            let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: keys) else { continue }
            for case let found as URL in walker where found.pathExtension == "jsonl" {
                let url = found.resolvingSymlinksInPath()
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey,
                                                                     .contentModificationDateKey]),
                      values.isRegularFile == true,
                      let size = values.fileSize,
                      let mtime = values.contentModificationDate,
                      seen.insert(url.path).inserted else { continue }
                result.append(Candidate(url: url, path: url.path, kind: source.kind,
                                        readsLimits: source.readsLimits, size: Int64(size), mtime: mtime))
            }
        }
        return result.sorted { $0.path < $1.path }
    }

    // MARK: Reading

    /// Bytes in `[from, to)`; nil if the file cannot be read.
    private func read(_ url: URL, from: Int64, to: Int64) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(from))
            return try handle.read(upToCount: Int(to - from)) ?? Data()
        } catch { return nil }
    }

    /// Complete lines (terminated by `\n`) of `data`, plus the byte count they occupy.
    private func completeLines(in data: Data) -> (lines: [Data], consumed: Int) {
        guard let lastNewline = data.lastIndex(of: 0x0A) else { return ([], 0) }
        let end = lastNewline + 1
        var lines: [Data] = []
        var start = data.startIndex
        while start < end, let newline = data[start..<end].firstIndex(of: 0x0A) {
            if newline > start { lines.append(data[start..<newline]) }
            start = newline + 1
        }
        return (lines, end - data.startIndex)
    }

    // MARK: Claude

    private func indexClaude(_ file: Candidate, stored: FileOffset?) throws -> Int {
        var start = stored?.offset ?? 0
        if start > file.size { start = 0 }
        guard let data = read(file.url, from: start, to: file.size) else { return 0 }
        let (lines, consumed) = completeLines(in: data)
        let events = lines.compactMap { ClaudeLogParser.parse(line: $0) }
        let inserted = events.isEmpty ? 0 : try store.insert(events)
        try store.setOffset(FileOffset(offset: start + Int64(consumed), size: file.size, mtime: file.mtime),
                            for: file.path)
        return inserted
    }

    // MARK: Codex

    /// Codex needs the running total, so a changed file is always re-read from the start.
    private func indexCodex(_ file: Candidate, newestSnapshot: inout Date?) throws -> Int {
        guard let data = read(file.url, from: 0, to: file.size) else { return 0 }
        let (lines, consumed) = completeLines(in: data)
        var parser = CodexSessionParser(sessionID: file.url.deletingPathExtension().lastPathComponent)
        var events: [UsageEvent] = []
        var snapshots: [LimitSnapshot] = []
        for line in lines {
            let (event, limits) = parser.consume(line: line)
            if let event { events.append(event) }
            if let limits, file.readsLimits, newestSnapshot.map({ limits.takenAt > $0 }) ?? true {
                snapshots.append(limits)
                newestSnapshot = limits.takenAt
            }
        }
        let inserted = events.isEmpty ? 0 : try store.insert(events)
        for snapshot in snapshots { try store.insert(snapshot) }
        try store.setOffset(FileOffset(offset: Int64(consumed), size: file.size, mtime: file.mtime), for: file.path)
        return inserted
    }
}
