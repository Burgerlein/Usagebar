import Testing
import Foundation
@testable import UsagebarCore

struct AntigravityProviderTests {
    private let now = Date(timeIntervalSince1970: 1_797_583_287)  // 2026-12-18T08:41:27Z
    private let agy = URL(fileURLWithPath: "/fake/agy")

    private func fixture() throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().appendingPathComponent("Fixtures/agy-usage.json")
        return try Data(contentsOf: url)
    }

    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    @Test func parsesTwoWindowsPerGroup() throws {
        let windows = try AntigravityProvider.parse(fixture())
        #expect(windows == [
            LimitWindow(name: "Gemini 5h", minutes: 300, usedPercent: 0, resetsAt: date("2026-12-18T17:33:44Z")),
            LimitWindow(name: "Gemini Woche", minutes: 10080, usedPercent: 98, resetsAt: date("2026-12-20T14:19:34Z")),
            LimitWindow(name: "Claude & GPT 5h", minutes: 300, usedPercent: 10, resetsAt: date("2026-12-18T12:40:46Z")),
            LimitWindow(name: "Claude & GPT Woche", minutes: 10080, usedPercent: 55, resetsAt: date("2026-12-22T19:23:43Z")),
        ])
    }

    @Test func toleratesMissingResetAndUnknownLines() throws {
        let response = "Usage:\nClaude and GPT models\tFive Hour Limit Remaining\t100%\t\nOther Group\tMonthly Thing\t5%\t\n"
        let data = try JSONSerialization.data(withJSONObject: ["response": response])
        #expect(try AntigravityProvider.parse(data) == [
            LimitWindow(name: "Claude & GPT 5h", minutes: 300, usedPercent: 0, resetsAt: nil),
        ])
    }

    @Test func unreadableOutputThrows() {
        #expect(throws: AntigravityError.badResponse) { try AntigravityProvider.parse(Data("oops".utf8)) }
        let empty = try! JSONSerialization.data(withJSONObject: ["response": "nothing here"])
        #expect(throws: AntigravityError.badResponse) { try AntigravityProvider.parse(empty) }
    }

    @Test func notInstalledWithoutBinary() async {
        let provider = AntigravityProvider(locate: { nil }, run: { _, _, _ in
            Issue.record("must not run"); return Data()
        })
        await #expect(throws: AntigravityError.notInstalled) { try await provider.fetch(now: now, manual: false) }
        #expect(AntigravityError.notInstalled.errorDescription == "agy nicht installiert")
    }

    @Test func runsUsageCommandAndCachesForFiveMinutes() async throws {
        let calls = Calls()
        let body = try fixture()
        let agy = self.agy
        let provider = AntigravityProvider(locate: { agy }, run: { exe, args, timeout in
            calls.record("\(exe.path) \(args.joined(separator: " ")) \(timeout)")
            return body
        })
        let first = try await provider.fetch(now: now, manual: false)
        #expect(calls.all == ["/fake/agy -p /usage --output-format json 20.0 seconds"])
        #expect(first.account == AccountID(provider: .gemini, key: "antigravity"))
        #expect(first.takenAt == now)
        #expect(first.windows.count == 4)
        #expect(!first.stale)

        let cached = try await provider.fetch(now: now.addingTimeInterval(299), manual: false)
        #expect(cached == first)
        #expect(calls.all.count == 1)
        _ = try await provider.fetch(now: now.addingTimeInterval(120), manual: true)   // manual bypasses
        #expect(calls.all.count == 2)
        _ = try await provider.fetch(now: now.addingTimeInterval(500), manual: false)  // 5 min after the last run
        #expect(calls.all.count == 3)
    }

    @Test func failuresAreCachedToo() async throws {
        let calls = Calls()
        let agy = self.agy
        let provider = AntigravityProvider(locate: { agy }, run: { _, _, _ in
            calls.record("run"); throw AntigravityError.timeout
        })
        await #expect(throws: AntigravityError.timeout) { try await provider.fetch(now: now, manual: false) }
        await #expect(throws: AntigravityError.timeout) { try await provider.fetch(now: now.addingTimeInterval(60), manual: false) }
        #expect(calls.all.count == 1)
    }

    // MARK: Process runner

    @Test func processRunnerReturnsStdout() async throws {
        let data = try await AntigravityProvider.runProcess(URL(fileURLWithPath: "/bin/echo"), ["hello"], .seconds(5))
        #expect(String(decoding: data, as: UTF8.self) == "hello\n")
    }

    @Test func processRunnerKillsOnTimeout() async throws {
        let start = Date()
        await #expect(throws: AntigravityError.timeout) {
            _ = try await AntigravityProvider.runProcess(URL(fileURLWithPath: "/bin/sleep"), ["10"], .milliseconds(300))
        }
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test func processRunnerReportsFailureExit() async throws {
        await #expect(throws: AntigravityError.failed(1)) {
            _ = try await AntigravityProvider.runProcess(URL(fileURLWithPath: "/usr/bin/false"), [], .seconds(5))
        }
    }

    @Test func smokeAgainstRealAgy() async throws {
        guard ProcessInfo.processInfo.environment["USAGEBAR_SMOKE"] == "1" else { return }
        let snapshot = try await AntigravityProvider().fetch(now: Date(), manual: true)
        for w in snapshot.windows { print("antigravity window:", w.name, w.usedPercent, w.minutes) }
    }
}

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [String] = []
    func record(_ s: String) { lock.withLock { calls.append(s) } }
    var all: [String] { lock.withLock { calls } }
}
