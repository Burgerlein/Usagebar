import Foundation

public struct ClaudeAccount: Hashable, Codable, Sendable {
    public let configDir: String
    public var name: String
    public var id: AccountID { .init(provider: .claude, key: configDir) }
    public init(configDir: String, name: String) { self.configDir = configDir; self.name = name }
}

public enum ClaudeAccounts {
    /// `~/.claude` as "Standard" plus every `~/.claude-config/*.sh` that exports `CLAUDE_CONFIG_DIR`.
    public static func discover(home: URL) -> [ClaudeAccount] {
        let standardDir = home.appendingPathComponent(".claude").path
        var accounts = [ClaudeAccount(configDir: standardDir, name: "Standard")]
        var seen: Set<String> = [standardDir]
        var order: [String] = []
        var names: [String: String] = [:]

        let scriptsDir = home.appendingPathComponent(".claude-config")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: scriptsDir.path)) ?? []
        for file in files.sorted() where file.hasSuffix(".sh") {
            let url = scriptsDir.appendingPathComponent(file)
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  let dir = configDir(in: text), dir != standardDir else { continue }
            let name = scriptName(in: text) ?? String(file.dropLast(3))
            if let existing = names[dir] {
                // Several scripts for one dir: prefer a human name over the dir's own slug.
                if isSlug(existing, of: dir) && !isSlug(name, of: dir) { names[dir] = name }
            } else {
                names[dir] = name
                order.append(dir)
            }
        }
        for dir in order where seen.insert(dir).inserted {
            accounts.append(ClaudeAccount(configDir: dir, name: names[dir]!))
        }
        return accounts
    }

    private static func isSlug(_ name: String, of dir: String) -> Bool {
        let base = URL(fileURLWithPath: dir).lastPathComponent
        return name == base || name == base.replacingOccurrences(of: "claude-", with: "", options: .anchored)
    }

    private static func configDir(in script: String) -> String? {
        let pattern = #"(?m)^\s*export\s+CLAUDE_CONFIG_DIR=(?:'([^']*)'|"([^"]*)"|(\S+))"#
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
