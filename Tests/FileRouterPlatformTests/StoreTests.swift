import FileRouterCore
import Foundation
import Testing

@testable import FileRouterPlatform

@Suite struct SafetyTests {
    @Test func sandboxWritesStayInsideTheFolder() throws {
        let box = try Sandbox()
        let entry = HandlerEntry.make(.fileExtension("frtest"), roleAll: "com.apple.textedit")
        try box.seed([entry])
        #expect(FileManager.default.fileExists(atPath: box.paths.lsPreferencesFile.path))
        #expect(try box.entries() == [entry])
        #expect(try HandlerStore(paths: box.paths).readFromCache() == [entry])
    }

    @Test func liveHooksRefuseATestFolder() throws {
        let box = try Sandbox()
        let engine = Engine(paths: box.paths, helperAppURL: nil, resolver: box.resolver, hooks: .live)
        #expect(throws: EngineError.self) { try engine.apply(RouterConfig(groups: ["pdf": "x"])) }
        #expect(throws: EngineError.self) { try engine.undo() }
    }

    @Test func unreadableSettingsFileIsAnErrorNotEmpty() throws {
        let box = try Sandbox()
        try FileManager.default.createDirectory(
            at: box.paths.lsPreferencesFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not a plist".utf8).write(to: box.paths.lsPreferencesFile)
        #expect(throws: HandlerStoreError.self) { try box.entries() }
    }

    @Test func missingSettingsFileIsEmpty() throws {
        #expect(try Sandbox().entries().isEmpty)
    }
}

@Suite struct SnapshotAndJournalTests {
    @Test func snapshotReadsBackAndKeepsInitial() throws {
        let box = try Sandbox()
        let store = SnapshotStore(paths: box.paths)
        let a = [HandlerEntry.make(.fileExtension("a"), roleAll: "x")]
        let s1 = try store.save(a, note: "one")
        #expect(s1.entries == a)
        _ = try store.save([], note: "two")
        #expect(try store.load(SnapshotStore.initialID).entries == a)
    }

    @Test func journalRoundTrips() throws {
        let box = try Sandbox()
        let journal = JournalStore(paths: box.paths)
        let r = JournalRecord(snapshotID: "s", note: "n", changes: [])
        try journal.append(r)
        #expect(try journal.load().map(\.id) == [r.id])
        try journal.markUndone(r.id)
        #expect(try journal.lastActive() == nil)
    }

    @Test func lockIsExclusive() throws {
        let box = try Sandbox()
        let first = try WriteLock(paths: box.paths)
        #expect(throws: LockError.self) { try WriteLock(paths: box.paths) }
        withExtendedLifetime(first) {}
    }
}

@Suite struct EngineSandboxTests {
    @Test func applyAndUndoRoundTrip() throws {
        let box = try Sandbox()
        let other = HandlerEntry(raw: ["LSHandlerURLScheme": .string("https"), LSKeys.roleAll: .string("app.zen")])
        try box.seed([other])
        let engine = box.engine()
        let config = RouterConfig(groups: ["config": "dev.zed.Zed"])
        let report = try engine.apply(config)
        #expect(!report.changes.isEmpty)
        #expect(box.restarts == 1)
        #expect(try box.entries().contains(other))

        _ = try engine.undo()
        #expect(try box.entries() == [other])
        #expect(box.restarts == 2)
    }
}
