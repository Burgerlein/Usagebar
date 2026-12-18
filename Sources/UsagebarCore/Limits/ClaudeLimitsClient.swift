import Foundation
import Security

public enum ClaudeLimitsError: Error, Equatable {
    case noCredentials, tokenExpired, http(Int), badResponse
    /// The user denied (or could not be asked for) keychain access.
    case keychainDenied
}

public protocol CredentialReader: Sendable {
    func readGenericPassword(service: String) throws -> Data?
}

public struct KeychainReadError: Error, Equatable {
    public let status: OSStatus
    public init(status: OSStatus) { self.status = status }

    /// The user cancelled the access prompt, failed to authenticate, or no prompt could be shown.
    var isDenial: Bool {
        [errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed].contains(status)
    }
}

/// Read-only access to the macOS keychain. Never writes, never refreshes.
public struct KeychainCredentialReader: CredentialReader {
    public init() {}
    public func readGenericPassword(service: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainReadError(status: status) }
        return result as? Data
    }
}

public struct ClaudeLimitsClient: Sendable {
    private let credentials: CredentialReader
    private let session: URLSession
    private let home: URL

    public init(credentials: CredentialReader, session: URLSession = .shared,
                home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.credentials = credentials; self.session = session; self.home = home
    }

    public func fetch(_ account: ClaudeAccount, now: Date) async throws -> LimitSnapshot {
        let service = ClaudeAccounts.keychainService(configDir: account.configDir, home: home)
        let stored: Data?
        do {
            stored = try credentials.readGenericPassword(service: service)
        } catch let error as KeychainReadError where error.isDenial {
            throw ClaudeLimitsError.keychainDenied
        }
        guard let raw = stored else { throw ClaudeLimitsError.noCredentials }
        guard let json = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let oauth = json["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty else {
            throw ClaudeLimitsError.noCredentials
        }
        if let expiresMs = (oauth["expiresAt"] as? NSNumber)?.doubleValue,
           Date(timeIntervalSince1970: expiresMs / 1000) < now {
            throw ClaudeLimitsError.tokenExpired
        }

        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ClaudeLimitsError.badResponse }
        guard (200..<300).contains(http.statusCode) else { throw ClaudeLimitsError.http(http.statusCode) }
        let windows = try Self.parse(data, account: account.id, now: now)
        return LimitSnapshot(account: account.id, takenAt: now, windows: windows, stale: false)
    }

    public static func parse(_ data: Data, account: AccountID, now: Date) throws -> [LimitWindow] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ClaudeLimitsError.badResponse
        }
        let specs: [(key: String, name: String, minutes: Int)] = [
            ("five_hour", "5h", 300), ("seven_day", "Woche", 10080),
        ]
        return specs.compactMap { spec in
            guard let obj = root[spec.key] as? [String: Any],
                  let used = (obj["utilization"] as? NSNumber)?.doubleValue else { return nil }
            let reset = (obj["resets_at"] as? String).flatMap(parseDate)
            return LimitWindow(name: spec.name, minutes: spec.minutes, usedPercent: used, resetsAt: reset)
        }
    }

    private static func parseDate(_ s: String) -> Date? {
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = frac.date(from: s) { return d }
        let plain = ISO8601DateFormatter()
        if let d = plain.date(from: s) { return d }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSSSSSxxx", "yyyy-MM-dd'T'HH:mm:ss.SSSxxx"] {
            df.dateFormat = format
            if let d = df.date(from: s) { return d }
        }
        return nil
    }
}
