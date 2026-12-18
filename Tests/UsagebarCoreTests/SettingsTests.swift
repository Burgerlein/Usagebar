import Foundation
import Testing
@testable import UsagebarCore

private let validJSON = #"{"asOf": "2027-01-01", "models": {"m-1": {"input": 1, "output": 2, "cacheWrite": 3, "cacheRead": 4}}}"#

private func tempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@Suite struct AccountSettingsTests {
    let discovered = [ClaudeAccount(configDir: "/h/.claude", name: "Standard"),
                      ClaudeAccount(configDir: "/h/.claude-work", name: "work")]

    @Test func emptySettingsIsIdentity() {
        #expect(AccountSettings().applying(to: discovered) == discovered)
    }

    @Test func renameApplied() {
        let s = AccountSettings(renames: ["/h/.claude-work": "Arbeit"])
        #expect(s.applying(to: discovered).map(\.name) == ["Standard", "Arbeit"])
    }

    @Test func manualDirAppendedWithLastComponentName() {
        let s = AccountSettings(manualConfigDirs: ["/x/extra"])
        let r = s.applying(to: discovered)
        #expect(r.count == 3)
        #expect(r[2] == ClaudeAccount(configDir: "/x/extra", name: "extra"))
    }

    @Test func manualDirUsesRename() {
        let s = AccountSettings(renames: ["/x/extra": "Extra!"], manualConfigDirs: ["/x/extra"])
        #expect(s.applying(to: discovered)[2].name == "Extra!")
    }

    @Test func manualDuplicateOfDiscoveredIgnored() {
        let s = AccountSettings(manualConfigDirs: ["/h/.claude-work", "/x/a", "/x/a"])
        #expect(s.applying(to: discovered).map(\.configDir) == ["/h/.claude", "/h/.claude-work", "/x/a"])
    }
}

@Suite struct PriceStoreTests {
    @Test func invalidImportThrowsAndKeepsExistingFile() throws {
        let dir = try tempDir()
        let custom = dir.appendingPathComponent("prices.json")
        try Data(validJSON.utf8).write(to: custom)
        let bad = dir.appendingPathComponent("bad.json")
        try Data("not json".utf8).write(to: bad)
        #expect(throws: (any Error).self) { try PriceStore.importFile(bad, to: custom) }
        #expect(try String(contentsOf: custom, encoding: .utf8) == validJSON)
    }

    @Test func validImportWritesAndReturnsTable() throws {
        let dir = try tempDir()
        let src = dir.appendingPathComponent("src.json")
        try Data(validJSON.utf8).write(to: src)
        let custom = dir.appendingPathComponent("sub/prices.json")
        let table = try PriceStore.importFile(src, to: custom)
        #expect(table.asOf == "2027-01-01")
        #expect(try PriceStore.load(customURL: custom).asOf == "2027-01-01")
    }

    @Test func loadFallsBackToBundledWhenMissingOrCorrupt() throws {
        let dir = try tempDir()
        let custom = dir.appendingPathComponent("prices.json")
        let bundled = try PriceTable.bundled()
        #expect(try PriceStore.load(customURL: custom).asOf == bundled.asOf)
        try Data("garbage".utf8).write(to: custom)
        #expect(try PriceStore.load(customURL: custom).asOf == bundled.asOf)
    }
}
