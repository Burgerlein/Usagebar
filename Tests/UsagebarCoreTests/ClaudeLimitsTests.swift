import Testing
import Foundation
@testable import UsagebarCore

private struct FakeReader: CredentialReader {
    let data: Data?
    func readGenericPassword(service: String) throws -> Data? { data }
}

private struct ThrowingReader: CredentialReader {
    let status: OSStatus
    func readGenericPassword(service: String) throws -> Data? { throw KeychainReadError(status: status) }
}

private final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (status, body) = Self.handler!(request)
        let resp = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite(.serialized)
struct ClaudeLimitsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let account = ClaudeAccount(configDir: "/tmp/x", name: "x")

    private func fixture() throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/oauth-usage.json")
        return try Data(contentsOf: url)
    }

    private func creds(expiresAtMs: Double) -> Data {
        Data(#"{"claudeAiOauth":{"accessToken":"TEST-TOKEN","refreshToken":"r","expiresAt":\#(expiresAtMs)}}"#.utf8)
    }

    private func stubSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: cfg)
    }

    @Test func parsesFixture() throws {
        let windows = try ClaudeLimitsClient.parse(fixture(), account: account.id, now: now)
        #expect(windows.map(\.name) == ["5h", "Woche"])
        #expect(windows.map(\.minutes) == [300, 10080])
        #expect(windows[0].usedPercent == 84.0)
        #expect(windows[1].usedPercent == 61.0)
        let iso = ISO8601DateFormatter()
        #expect(windows[0].resetsAt == iso.date(from: "2026-12-18T13:20:00Z"))
        #expect(windows[1].resetsAt == iso.date(from: "2026-12-22T08:00:00Z"))
    }

    @Test func omitsMissingWindowAndToleratesNullReset() throws {
        let data = Data(#"{"five_hour":{"utilization":5,"resets_at":null},"unknown":{"x":1}}"#.utf8)
        let windows = try ClaudeLimitsClient.parse(data, account: account.id, now: now)
        #expect(windows.count == 1)
        #expect(windows[0].resetsAt == nil)
    }

    @Test func badJSONThrowsBadResponse() {
        #expect(throws: ClaudeLimitsError.badResponse) {
            try ClaudeLimitsClient.parse(Data("nope".utf8), account: account.id, now: now)
        }
    }

    @Test func missingCredentialsThrowsNoCredentials() async {
        let client = ClaudeLimitsClient(credentials: FakeReader(data: nil))
        await #expect(throws: ClaudeLimitsError.noCredentials) { try await client.fetch(account, now: now) }
    }

    @Test(arguments: [errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed])
    func deniedKeychainThrowsKeychainDenied(status: OSStatus) async {
        let client = ClaudeLimitsClient(credentials: ThrowingReader(status: status))
        await #expect(throws: ClaudeLimitsError.keychainDenied) { try await client.fetch(account, now: now) }
    }

    @Test func otherKeychainErrorIsPassedThrough() async {
        let client = ClaudeLimitsClient(credentials: ThrowingReader(status: errSecInternalError))
        await #expect(throws: KeychainReadError(status: errSecInternalError)) { try await client.fetch(account, now: now) }
    }

    @Test func expiredTokenThrowsWithoutRequest() async {
        StubProtocol.handler = { _ in Issue.record("request must not be sent"); return (500, Data()) }
        let expired = (now.timeIntervalSince1970 - 10) * 1000
        let client = ClaudeLimitsClient(credentials: FakeReader(data: creds(expiresAtMs: expired)), session: stubSession())
        await #expect(throws: ClaudeLimitsError.tokenExpired) { try await client.fetch(account, now: now) }
    }

    @Test func fetchSendsHeadersAndBuildsSnapshot() async throws {
        let body = try fixture()
        StubProtocol.handler = { req in
            #expect(req.url?.absoluteString == "https://api.anthropic.com/api/oauth/usage")
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer TEST-TOKEN")
            #expect(req.value(forHTTPHeaderField: "anthropic-beta") == "oauth-2025-04-20")
            return (200, body)
        }
        let valid = (now.timeIntervalSince1970 + 3600) * 1000
        let client = ClaudeLimitsClient(credentials: FakeReader(data: creds(expiresAtMs: valid)), session: stubSession())
        let snap = try await client.fetch(account, now: now)
        #expect(snap.account == account.id)
        #expect(snap.takenAt == now)
        #expect(snap.stale == false)
        #expect(snap.windows.count == 2)
    }

    @Test func httpErrorSurfacesStatus() async {
        StubProtocol.handler = { _ in (429, Data()) }
        let valid = (now.timeIntervalSince1970 + 3600) * 1000
        let client = ClaudeLimitsClient(credentials: FakeReader(data: creds(expiresAtMs: valid)), session: stubSession())
        await #expect(throws: ClaudeLimitsError.http(429)) { try await client.fetch(account, now: now) }
    }
}
