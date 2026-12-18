import Testing
import Foundation
@testable import UsagebarCore

@Suite(.serialized)
struct AntigravityProviderTests {
    // 2026-12-18T08:41:27Z: Claude reset is 5 h away, Gemini reset ~2 days away.
    private let now = Date(timeIntervalSince1970: 1_797_583_287)

    private func fixture() throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().appendingPathComponent("Fixtures/antigravity-status.json")
        return try Data(contentsOf: url)
    }

    private func daemonDir(files: [String: String]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, content) in files {
            try content.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        return dir
    }

    private func daemonJSON(pid: Int32, port: Int = 51040) -> String {
        #"{"pid":\#(pid),"httpPort":\#(port),"httpsPort":1,"lsVersion":"1.6.0","csrfToken":"TEST-TOKEN","subclientType":"cli"}"#
    }

    @Test func parsesGroupedWindows() throws {
        let windows = try AntigravityProvider.parse(fixture(), now: now)
        #expect(windows.map(\.name) == ["Gemini", "Claude (Antigravity)", "Exhausted Model (High)"])
        #expect(windows[0].minutes == 10080)
        #expect(abs(windows[0].usedPercent - 98.346135) < 1e-6)
        #expect(windows[0].resetsAt == ISO8601DateFormatter().date(from: "2026-12-20T14:19:34Z"))
        #expect(windows[1].minutes == 300)
        #expect(windows[1].usedPercent == 0)
        // Missing remainingFraction (proto3 zero) = exhausted.
        #expect(windows[2].usedPercent == 100)
    }

    @Test func geminiStaysWeeklyShortlyBeforeReset() throws {
        let json = #"{"userStatus":{"cascadeModelConfigData":{"clientModelConfigs":[{"label":"Gemini 4 Neon (High)","quotaInfo":{"remainingFraction":0.2,"resetTime":"2026-12-18T10:00:00Z"}}]}}}"#
        let windows = try AntigravityProvider.parse(Data(json.utf8), now: now) // reset 1 h 19 min away
        #expect(windows.count == 1)
        #expect(windows[0].minutes == 10080)
    }

    @Test func urlErrorMapsToNotRunning() async throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let dir = try daemonDir(files: ["cli_\(pid).json": daemonJSON(pid: pid)])
        let provider = AntigravityProvider(daemonDirectory: dir, send: { _ in throw URLError(.cannotConnectToHost) })
        await #expect(throws: AntigravityError.notRunning) { try await provider.fetch(now: now) }
    }

    @Test func notRunningWhenDirEmpty() async throws {
        let dir = try daemonDir(files: [:])
        let provider = AntigravityProvider(daemonDirectory: dir, send: { _ in Issue.record("no request expected"); return (Data(), 200) })
        await #expect(throws: AntigravityError.notRunning) { try await provider.fetch(now: now) }
        #expect(AntigravityError.notRunning.errorDescription == "Antigravity-CLI nicht aktiv")
    }

    @Test func notRunningWhenOnlyDeadPids() async throws {
        let dir = try daemonDir(files: ["cli_999999.json": daemonJSON(pid: 999999)])
        let provider = AntigravityProvider(daemonDirectory: dir, send: { _ in Issue.record("no request expected"); return (Data(), 200) })
        await #expect(throws: AntigravityError.notRunning) { try await provider.fetch(now: now) }
    }

    @Test func requestGoesToLoopbackWithCsrfHeader() async throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let dir = try daemonDir(files: ["cli_\(pid).json": daemonJSON(pid: pid, port: 51234)])
        let body = try fixture()
        let captured = Captured()
        let provider = AntigravityProvider(daemonDirectory: dir, send: { request in
            captured.set(request)
            return (body, 200)
        })
        let snapshot = try await provider.fetch(now: now)
        let request = try #require(captured.value)
        #expect(request.url?.absoluteString ==
                "http://127.0.0.1:51234/exa.language_server_pb.LanguageServerService/GetUserStatus")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "x-codeium-csrf-token") == "TEST-TOKEN")
        #expect(request.value(forHTTPHeaderField: "Connect-Protocol-Version") == "1")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(snapshot.account == AccountID(provider: .gemini, key: "antigravity"))
        #expect(snapshot.windows.count == 3)
        #expect(!snapshot.stale)
    }

    @Test func httpErrorThrows() async throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let dir = try daemonDir(files: ["cli_\(pid).json": daemonJSON(pid: pid)])
        let provider = AntigravityProvider(daemonDirectory: dir, send: { _ in (Data(), 401) })
        await #expect(throws: AntigravityError.http(401)) { try await provider.fetch(now: now) }
    }

    @Test func smokeAgainstRealDaemon() async throws {
        guard ProcessInfo.processInfo.environment["USAGEBAR_SMOKE"] == "1" else { return }
        let snapshot: LimitSnapshot
        do { snapshot = try await AntigravityProvider().fetch(now: Date()) }
        catch AntigravityError.notRunning { print("antigravity: not running"); return }
        for w in snapshot.windows { print("antigravity window:", w.name, w.usedPercent, w.minutes) }
    }
}

private final class Captured: @unchecked Sendable {
    private let lock = NSLock()
    private var request: URLRequest?
    func set(_ r: URLRequest) { lock.withLock { request = r } }
    var value: URLRequest? { lock.withLock { request } }
}
