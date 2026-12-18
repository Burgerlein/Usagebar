import Foundation
import CryptoKit

public struct ClaudeAccount: Hashable, Codable, Sendable {
    public let configDir: String
    public var name: String
    public var id: AccountID { .init(provider: .claude, key: configDir) }
    public init(configDir: String, name: String) { self.configDir = configDir; self.name = name }
}

public enum ClaudeAccounts {
    private static let standardService = "Claude Code-credentials"

    /// `~/.claude` as "Standard" plus every `~/.claude-config/*.sh` that exports `CLAUDE_CONFIG_DIR`.
    public static func discover(home: URL) -> [ClaudeAccount] {
        let standardDir = home.appendingPathComponent(".claude").path
        var accounts = [ClaudeAccount(configDir: standardDir, name: "Standard")]
        var seen: Set<String> = [standardDir]

        let scriptsDir = home.appendingPathComponent(".claude-config")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: scriptsDir.path)) ?? []
        for file in files.sorted() where file.hasSuffix(".sh") {
            let url = scriptsDir.appendingPathComponent(file)
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  let dir = configDir(in: text), seen.insert(dir).inserted else { continue }
            let fallback = String(file.dropLast(3))
            accounts.append(ClaudeAccount(configDir: dir, name: scriptName(in: text) ?? fallback))
        }
        return accounts
    }

    /// `"Claude Code-credentials"` for `~/.claude`, else suffixed with the first 8 hex chars of sha256(configDir).
    public static func keychainService(configDir: String, home: URL) -> String {
        if configDir == home.appendingPathComponent(".claude").path { return standardService }
        let digest = SHA256.hash(data: Data(configDir.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return standardService + "-" + hex.prefix(8)
    }

    private static func configDir(in script: String) -> String? {
        let pattern = #"export\s+CLAUDE_CONFIG_DIR=(?:'([^']*)'|"([^"]*)"|(\S+))"#
        return firstMatch(pattern, in: script)
    }

    private static func scriptName(in script: String) -> String? {
        firstMatch(#"Starts the Claude CLI on "([^"]+)""#, in: script)
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        for i in 1..<match.numberOfRanges {
            if let r = Range(match.range(at: i), in: text), !text[r].isEmpty { return String(text[r]) }
        }
        return nil
    }
}
