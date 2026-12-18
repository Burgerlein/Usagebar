import Testing
import Foundation
@testable import UsagebarCore

struct ClaudeAccountsTests {
    private let home = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/claude-home")

    @Test func keychainServiceHashesConfigDir() {
        let service = ClaudeAccounts.keychainService(
            configDir: "/Users/test/.claude-config/claude-a1b2c3d4", home: home)
        #expect(service == "Claude Code-credentials-7c311f07")
    }

    @Test func keychainServiceForStandardDir() {
        let std = home.appendingPathComponent(".claude").path
        #expect(ClaudeAccounts.keychainService(configDir: std, home: home) == "Claude Code-credentials")
    }

    @Test func discoverFindsStandardAndScriptAccounts() {
        let accounts = ClaudeAccounts.discover(home: home)
        #expect(accounts.count == 2)
        #expect(accounts[0].name == "Standard")
        #expect(accounts[0].configDir == home.appendingPathComponent(".claude").path)
        #expect(accounts[1].name == "privat")
        #expect(accounts[1].configDir == "/Users/test/.claude-config/claude-a1b2c3d4")
        #expect(accounts[1].id == AccountID(provider: .claude, key: accounts[1].configDir))
    }
}
