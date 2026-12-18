import Foundation
import Darwin

public enum AntigravityError: Error, Equatable, LocalizedError {
    case notRunning, http(Int), badResponse

    public var errorDescription: String? {
        switch self {
        case .notRunning: "Antigravity-CLI nicht aktiv"
        case .http: "Antigravity nicht erreichbar"
        case .badResponse: "Antigravity-Antwort unlesbar"
        }
    }
}

/// Reads the Gemini/Claude quota groups from the local Antigravity CLI daemon (unofficial, may break
/// with updates). Talks to 127.0.0.1 only; the CSRF token from the daemon file is never logged or stored.
public struct AntigravityProvider: LimitProvider {
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, Int)

    public let account = AccountID(provider: .gemini, key: "antigravity")
    public let name = "Gemini · Antigravity"

    private let daemonDirectory: URL
    private let send: Send

    public static let defaultDaemonDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini/antigravity-cli/daemon")

    public static let urlSessionSend: Send = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    public init(daemonDirectory: URL = AntigravityProvider.defaultDaemonDirectory,
                send: @escaping Send = AntigravityProvider.urlSessionSend) {
        self.daemonDirectory = daemonDirectory; self.send = send
    }

    public func fetch(now: Date) async throws -> LimitSnapshot {
        let daemon = try discover()
        var request = URLRequest(url: URL(string:
            "http://127.0.0.1:\(daemon.port)/exa.language_server_pb.LanguageServerService/GetUserStatus")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.httpBody = Data("{}".utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.setValue(daemon.token, forHTTPHeaderField: "x-codeium-csrf-token")
        let data: Data, status: Int
        do { (data, status) = try await send(request) }
        catch is URLError { throw AntigravityError.notRunning }
        guard (200..<300).contains(status) else { throw AntigravityError.http(status) }
        return LimitSnapshot(account: account, takenAt: now, windows: try Self.parse(data, now: now), stale: false)
    }

    // MARK: Discovery

    private struct Daemon { let port: Int; let token: String }

    /// Newest `cli_<pid>.json` whose process is alive.
    private func discover() throws -> Daemon {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: daemonDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let candidates = files
            .filter { $0.lastPathComponent.hasPrefix("cli_") && $0.pathExtension == "json" }
            .map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        for (url, _) in candidates {
            guard let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pid = (json["pid"] as? NSNumber)?.int32Value,
                  let port = (json["httpPort"] as? NSNumber)?.intValue,
                  let token = json["csrfToken"] as? String, !token.isEmpty,
                  kill(pid, 0) == 0 else { continue }
            return Daemon(port: port, token: token)
        }
        throw AntigravityError.notRunning
    }

    // MARK: Parsing

    private struct Response: Decodable {
        struct Status: Decodable {
            struct Data: Decodable { let clientModelConfigs: [Model]? }
            let cascadeModelConfigData: Data?
        }
        struct Model: Decodable {
            struct Quota: Decodable { let remainingFraction: Double?; let resetTime: String? }
            let label: String?
            let quotaInfo: Quota?
        }
        let userStatus: Status?
    }

    /// One window per distinct (family, remainingFraction, resetTime); models sharing a quota collapse.
    static func parse(_ data: Data, now: Date) throws -> [LimitWindow] {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw AntigravityError.badResponse
        }
        struct Key: Hashable { let name: String; let fraction: Double; let reset: String }
        var seen = Set<Key>()
        var windows: [LimitWindow] = []
        for model in response.userStatus?.cascadeModelConfigData?.clientModelConfigs ?? [] {
            // proto3 JSON omits zero values: quotaInfo without remainingFraction means exhausted.
            guard let quota = model.quotaInfo else { continue }
            let fraction = quota.remainingFraction ?? 0
            let label = model.label ?? "Antigravity"
            let name = label.hasPrefix("Gemini") ? "Gemini" : label.contains("Claude") ? "Claude (Antigravity)" : label
            guard seen.insert(Key(name: name, fraction: fraction, reset: quota.resetTime ?? "")).inserted else { continue }
            let reset = quota.resetTime.flatMap(parseDate)
            // Window length is fixed per known group; only unknown labels fall back to reset distance.
            let minutes = switch name {
            case "Gemini": 10080
            case "Claude (Antigravity)": 300
            default: (reset.map { $0.timeIntervalSince(now) <= 6 * 3600 } ?? false) ? 300 : 10080
            }
            windows.append(LimitWindow(name: name, minutes: minutes,
                                       usedPercent: min(100, max(0, (1 - fraction) * 100)), resetsAt: reset))
        }
        return windows
    }

    private static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }
}
