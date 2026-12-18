import Foundation

/// User edits on top of the discovered Claude accounts: renames and manually added config dirs.
public struct AccountSettings: Codable, Equatable, Sendable {
    /// configDir -> display name.
    public var renames: [String: String]
    public var manualConfigDirs: [String]

    public init(renames: [String: String] = [:], manualConfigDirs: [String] = []) {
        self.renames = renames
        self.manualConfigDirs = manualConfigDirs
    }

    /// Discovered accounts first (renamed where requested), then manual dirs not already present.
    public func applying(to discovered: [ClaudeAccount]) -> [ClaudeAccount] {
        var seen = Set<String>()
        var result: [ClaudeAccount] = []
        for account in discovered where seen.insert(account.configDir).inserted {
            result.append(ClaudeAccount(configDir: account.configDir, name: renames[account.configDir] ?? account.name))
        }
        for dir in manualConfigDirs where seen.insert(dir).inserted {
            let fallback = URL(fileURLWithPath: dir).lastPathComponent
            result.append(ClaudeAccount(configDir: dir, name: renames[dir] ?? fallback))
        }
        return result
    }
}
