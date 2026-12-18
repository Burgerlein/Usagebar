import Foundation
import Darwin

public enum AntigravityError: Error, Equatable, LocalizedError {
    case notInstalled, timeout, failed(Int32), badResponse

    public var errorDescription: String? {
        switch self {
        case .notInstalled: "agy nicht installiert"
        case .timeout: "Antigravity antwortet nicht"
        case .failed: "Antigravity-Abfrage fehlgeschlagen"
        case .badResponse: "Antigravity-Antwort unlesbar"
        }
    }
}

/// Reads the Antigravity quota groups by running `agy -p /usage --output-format json` (no shell, 20 s timeout).
/// Runs at most every 5 minutes; in between the last result (snapshot or error) is returned. A manual refresh
/// runs the command again.
public actor AntigravityProvider: LimitProvider {
    public typealias Run = @Sendable (_ executable: URL, _ arguments: [String], _ timeout: Duration) async throws -> Data

    public nonisolated let account = AccountID(provider: .gemini, key: "antigravity")
    public nonisolated let name = "Gemini · Antigravity"

    static let minInterval: TimeInterval = 300
    static let arguments = ["-p", "/usage", "--output-format", "json"]

    private let locate: @Sendable () -> URL?
    private let run: Run
    private let timeout: Duration
    private var lastRun: Date?
    private var lastResult: Result<LimitSnapshot, any Error>?
    private var inFlight: Task<LimitSnapshot, any Error>?

    public init(locate: @escaping @Sendable () -> URL? = AntigravityProvider.locateAgy,
                run: @escaping Run = AntigravityProvider.runProcess,
                timeout: Duration = .seconds(20)) {
        self.locate = locate; self.run = run; self.timeout = timeout
    }

    public func fetch(now: Date, manual: Bool) async throws -> LimitSnapshot {
        if let inFlight { return try await inFlight.value }
        if !manual, let lastRun, let lastResult, now.timeIntervalSince(lastRun) < Self.minInterval {
            return try lastResult.get()
        }
        guard let executable = locate() else { throw AntigravityError.notInstalled }
        let (run, timeout, account) = (self.run, self.timeout, self.account)
        let task = Task {
            let data = try await run(executable, Self.arguments, timeout)
            return LimitSnapshot(account: account, takenAt: now, windows: try Self.parse(data), stale: false)
        }
        inFlight = task
        lastRun = now
        let result: Result<LimitSnapshot, any Error>
        do { result = .success(try await task.value) } catch { result = .failure(error) }
        lastResult = result
        inFlight = nil
        return try result.get()
    }

    // MARK: Locating and running agy

    /// `~/.local/bin/agy`, else the first `agy` on `PATH` (plus the Homebrew dirs a GUI app's PATH lacks).
    public static func locateAgy() -> URL? {
        let fm = FileManager.default
        var dirs = [fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path]
        dirs += (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        dirs += ["/opt/homebrew/bin", "/usr/local/bin"]
        for dir in dirs where !dir.isEmpty {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent("agy")
            if fm.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    /// Runs `executable` directly (no shell) and returns its stdout. On timeout the process is terminated
    /// (SIGKILL one second later if still alive) and `.timeout` is thrown.
    public static func runProcess(_ executable: URL, _ arguments: [String], _ timeout: Duration) async throws -> Data {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let job = Job(process: process, output: stdout.fileHandleForReading)
        return try await withCheckedThrowingContinuation { continuation in
            job.start(continuation: continuation, timeout: timeout)
        }
    }

    /// Owns one process run; resumes its continuation exactly once.
    private final class Job: @unchecked Sendable {
        private let process: Process
        private let output: FileHandle
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Data, any Error>?

        init(process: Process, output: FileHandle) { self.process = process; self.output = output }

        func start(continuation: CheckedContinuation<Data, any Error>, timeout: Duration) {
            lock.withLock { self.continuation = continuation }
            let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [self] in
                guard finish(.failure(AntigravityError.timeout)) else { return }
                if process.isRunning {
                    process.terminate()
                    let pid = process.processIdentifier
                    DispatchQueue.global().asyncAfter(deadline: .now() + 1) { [self] in
                        if process.isRunning { kill(pid, SIGKILL) }
                    }
                }
            }
            DispatchQueue.global().async { [self] in
                do { try process.run() } catch {
                    _ = finish(.failure(AntigravityError.notInstalled))
                    return
                }
                let data = output.readDataToEndOfFile()
                process.waitUntilExit()
                let status = process.terminationStatus
                _ = finish(status == 0 ? .success(data) : .failure(AntigravityError.failed(status)))
            }
        }

        /// False if the run already finished (or timed out).
        private func finish(_ result: Result<Data, any Error>) -> Bool {
            let pending = lock.withLock { () -> CheckedContinuation<Data, any Error>? in
                defer { continuation = nil }
                return continuation
            }
            pending?.resume(with: result)
            return pending != nil
        }
    }

    // MARK: Parsing

    /// `response` lines: `<group>\t<period>\t<remaining %>\t<reset ISO>`; two windows per group (5h, Woche).
    static func parse(_ data: Data) throws -> [LimitWindow] {
        let start = data.firstIndex(of: UInt8(ascii: "{")) ?? data.startIndex
        guard let root = try? JSONSerialization.jsonObject(with: data[start...]) as? [String: Any],
              let response = root["response"] as? String else { throw AntigravityError.badResponse }
        var groups: [String] = []
        var windows: [String: [LimitWindow]] = [:]
        for line in response.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count >= 3, !fields[0].isEmpty,
                  let remaining = Double(fields[2].replacingOccurrences(of: "%", with: "")) else { continue }
            let period = fields[1].lowercased()
            let spec: (suffix: String, minutes: Int)
            if period.contains("five hour") || period.contains("5 hour") || period.contains("5h") {
                spec = ("5h", 300)
            } else if period.contains("week") {
                spec = ("Woche", 10080)
            } else { continue }
            let group = shortName(fields[0])
            if windows[group] == nil { groups.append(group) }
            let reset = fields.count > 3 ? parseDate(fields[3]) : nil
            windows[group, default: []].append(LimitWindow(
                name: "\(group) \(spec.suffix)", minutes: spec.minutes,
                usedPercent: min(100, max(0, 100 - remaining)), resetsAt: reset))
        }
        let result = groups.flatMap { windows[$0]!.sorted { $0.minutes < $1.minutes } }
        guard !result.isEmpty else { throw AntigravityError.badResponse }
        return result
    }

    static func shortName(_ group: String) -> String {
        switch group {
        case "Gemini Models": "Gemini"
        case "Claude and GPT models": "Claude & GPT"
        default: group.replacingOccurrences(of: " models", with: "", options: [.caseInsensitive])
        }
    }

    private static func parseDate(_ s: String) -> Date? {
        guard !s.isEmpty else { return nil }
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }
}
