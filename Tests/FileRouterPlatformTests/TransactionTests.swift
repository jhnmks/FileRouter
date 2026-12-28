import FileRouterCore
import Foundation
import Testing

@testable import FileRouterPlatform

/// Apply and undo as one transaction (audit C1, C2, C3, H2, H3, H5, M5, M6).
@Suite struct TransactionTests {
    let scheme = HandlerEntry(raw: ["LSHandlerURLScheme": .string("https"), LSKeys.roleAll: .string("app.zen")])
    let zedConfig = RouterConfig(groups: ["config": "dev.zed.Zed"])

    func journal(_ box: Sandbox) throws -> [JournalRecord] { try JournalStore(paths: box.paths).load() }

    @Test func failedRestartLeavesARecordThatCanBeFinished() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        box.failRestart = true
        #expect(throws: EngineError.self) { try engine.apply(zedConfig) }
        // Settings are written and there is a record, flagged as needing a restart.
        let pending = try #require(try engine.pendingRecord())
        #expect(pending.needsRestart == true)
        #expect(try box.entries().count > 1)
        // A retry finds nothing to write but still restarts lsd.
        let finished = try engine.finishPending()
        #expect(finished != nil)
        #expect(box.restarts == 1)
        #expect(try engine.pendingRecord() == nil)
        // And undo still works.
        _ = try engine.undo()
        #expect(try box.entries() == [scheme])
    }

    @Test func failedConfigSaveIsRecoverable() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        try box.writeConfig("{}")
        let dir = box.paths.configFile.deletingLastPathComponent()
        let engine = box.engine()
        let planned = try engine.plan(zedConfig)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        #expect(throws: (any Error).self) { try engine.apply(zedConfig, approved: planned) }
        // The write happened, so lsd was still restarted, and the record is unfinished.
        #expect(box.restarts == 1)
        #expect(try engine.pendingRecord() != nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        _ = try engine.finishPending()
        #expect(try ConfigStore(paths: box.paths).load() == zedConfig)
        #expect(try engine.pendingRecord() == nil)
    }

    @Test func failedUndoIsRetriedOnTheSameRecord() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(RouterConfig(groups: ["pdf": "com.apple.Preview"]))
        _ = try engine.apply(RouterConfig(groups: ["pdf": "com.apple.Preview", "config": "dev.zed.Zed"]))
        let afterSecond = try box.entries()

        box.failRestart = true
        #expect(throws: EngineError.self) { try engine.undo() }
        // The second apply isn't marked undone, so the next undo acts on it again, not on the first.
        let records = try journal(box)
        #expect(records.filter(\.isUndone).isEmpty)
        _ = try engine.undo()
        let afterUndo = try box.entries()
        #expect(afterUndo != afterSecond)
        #expect(afterUndo.contains { $0.roleAll == "com.apple.preview" })
        #expect(try journal(box).filter(\.isUndone).count == 1)
    }

    @Test func choiceOnlyChangeGetsItsOwnUndo() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(zedConfig)
        let typesAfterFirst = try box.entries()

        var second = zedConfig
        second.binaryAction = .editor
        let report = try engine.apply(second)
        #expect(report.changes.isEmpty)
        #expect(try journal(box).count == 2)

        _ = try engine.undo()
        // Only the choice goes back; the first apply's file types stay.
        #expect(try ConfigStore(paths: box.paths).load() == zedConfig)
        #expect(try box.entries() == typesAfterFirst)
    }

    @Test func commandLineUndoRestoresTheConfigBeforeTheEdit() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(zedConfig)

        // Edit the file by hand (as on the command line), then apply what the file says.
        try ConfigStore(paths: box.paths).save(RouterConfig(groups: ["config": "dev.zed.Zed", "pdf": "com.apple.Preview"]))
        let edited = try ConfigStore(paths: box.paths).load()
        _ = try engine.apply(edited)
        _ = try engine.undo()
        #expect(try ConfigStore(paths: box.paths).load() == zedConfig)
        #expect(try engine.plan(zedConfig).isEmpty)
    }

    @Test func undoKeepsLaterConfigEditsInABackup() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(zedConfig)
        let laterEdit = RouterConfig(groups: ["config": "dev.zed.Zed", "audio": "com.colliderli.iina"])
        try ConfigStore(paths: box.paths).save(laterEdit)

        let report = try engine.undo()
        let backup = try #require(report.configBackup)
        #expect(try ConfigStore.decode(Data(contentsOf: backup)) == laterEdit)
    }

    @Test func applyRefusesAPlanThatChangedSinceReview() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        let reviewed = try engine.plan(zedConfig)
        // Something else changes a type the plan touches.
        let key = try #require(reviewed.changes.first?.key)
        try box.seed([scheme, HandlerEntry.make(key, roleAll: "com.other.app")])
        #expect(throws: EngineError.self) { try engine.apply(zedConfig, approved: reviewed) }
        #expect(try journal(box).isEmpty)
    }

    @Test func undoRefusesWhenANewerRecordExists() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(zedConfig)
        let shown = try #require(try engine.undoPreview()).record.id
        _ = try engine.apply(RouterConfig(groups: ["config": "dev.zed.Zed", "pdf": "com.apple.Preview"]))
        #expect(throws: EngineError.self) { try engine.undo(recordID: shown) }
    }

    @Test func noSnapshotWhenNoFileTypeChanges() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(zedConfig)
        let before = try SnapshotStore(paths: box.paths).list().count
        var second = zedConfig
        second.binaryAction = .editor
        _ = try engine.apply(second)
        #expect(try SnapshotStore(paths: box.paths).list().count == before)
    }

    @Test func damagedRecordIsSkippedNotFatal() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(zedConfig)
        // Put a record that doesn't decode in front of the good one.
        let url = box.paths.journalFile
        var items = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [Any]
        items.insert(["id": "not a uuid"], at: 0)
        try JSONSerialization.data(withJSONObject: items).write(to: url)

        #expect(try JournalStore(paths: box.paths).damagedCount() == 1)
        _ = try engine.undo()
        #expect(try box.entries() == [scheme])
        #expect(try JournalStore(paths: box.paths).damagedCount() == 1)
    }

    @Test func historyIsLimited() throws {
        let box = try Sandbox()
        let store = JournalStore(paths: box.paths)
        for _ in 0..<(JournalStore.keep + 10) {
            try store.append(JournalRecord(snapshotID: "", note: "n", changes: [], state: .complete))
        }
        #expect(try store.load().count == JournalStore.keep)
    }

    /// Audit C6: Not Set must not overwrite a change another app made since.
    @Test func notSetLeavesAnotherAppsChange() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(RouterConfig(groups: ["pdf": "com.apple.Preview"]))
        let pdf = HandlerKey.type("com.adobe.pdf")
        var entries = try box.entries().filter { $0.key != pdf }
        let outside = HandlerEntry.make(pdf, roleAll: "com.other.reader")
        entries.append(outside)
        try box.seed(entries)

        let report = try engine.apply(RouterConfig())
        #expect(report.skippedReleases == [pdf])
        #expect(Planner.matches(pdf, in: try box.entries()) == [outside])
        #expect(try engine.ownership()[pdf] == nil)
    }

    /// Audit H1: releasing returns to the state just before FileRouter took the type.
    @Test func notSetReturnsToTheStateJustBeforeTakingOver() throws {
        let box = try Sandbox()
        let pdf = HandlerKey.type("com.adobe.pdf")
        let early = HandlerEntry.make(pdf, roleAll: "com.early.reader")
        try box.seed([scheme, early])
        let engine = box.engine()
        _ = try engine.apply(RouterConfig(groups: ["text": "com.apple.TextEdit"]))  // creates "initial" with early
        let userChoice = HandlerEntry.make(pdf, roleAll: "com.user.choice")
        try box.seed(try box.entries().filter { $0.key != pdf } + [userChoice])

        _ = try engine.apply(RouterConfig(groups: ["text": "com.apple.TextEdit", "pdf": "com.apple.Preview"]))
        _ = try engine.apply(RouterConfig(groups: ["text": "com.apple.TextEdit"]))
        #expect(Planner.matches(pdf, in: try box.entries()) == [userChoice])
    }

    /// Audit H9: Ask macOS gets a snapshot and an undo record, and skips types it can't set.
    @Test func askMacOSIsUndoable() async throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        let json = HandlerKey.type("public.json")
        let results = try await engine.askMacOS([
            json: "dev.zed.zed", .fileExtension("tf"): "dev.zed.zed", Desired.noExtensionKey: "dev.zed.zed",
        ])
        #expect(results.map(\.key) == [json])
        #expect(results.first?.ok == true)
        #expect(try SnapshotStore(paths: box.paths).list().count >= 1)
        _ = try engine.undo()
        #expect(try box.entries() == [scheme])
    }

    /// Roadmap 1: a moved app re-registers its helper, but only when files without an extension use it.
    @Test func movedAppReregistersHelperOnlyWhenInUse() throws {
        let box = try Sandbox()
        let helper = URL(fileURLWithPath: "/Applications/FileRouter.app/Contents/Helpers/FileRouter Helper.app")
        let engine = box.engine(helper: helper)
        try box.seed([scheme])
        #expect(engine.repairHelperIfMoved() == .notNeeded)

        try box.seed([scheme, HandlerEntry.make(Desired.noExtensionKey, roleAll: Identity.helperBundleID)])
        #expect(engine.repairHelperIfMoved() == .reregistered(previous: nil))
        #expect(engine.helperStatus().isCurrent)
        #expect(engine.repairHelperIfMoved() == .notNeeded)
    }

    /// Roadmap 2 / safety rule 9: uninstall releases everything, unregisters the helper, keeps or
    /// deletes the user's data as asked.
    @Test func uninstallReleasesEverythingAndKeepsChoices() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        try ConfigStore(paths: box.paths).save(zedConfig)
        _ = try engine.apply(zedConfig)
        let plan = try engine.plan(Engine.releasingAll(zedConfig))
        let report = try engine.prepareUninstall(zedConfig, approved: plan, deleteData: false)
        #expect(try box.entries() == [scheme])
        #expect(report.keptConfig != nil)
        #expect(try ConfigStore(paths: box.paths).load() == zedConfig)
    }

    @Test func uninstallCanDeleteEverything() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(zedConfig)
        let plan = try engine.plan(Engine.releasingAll(zedConfig))
        _ = try engine.prepareUninstall(zedConfig, approved: plan, deleteData: true)
        #expect(try box.entries() == [scheme])
        #expect(!FileManager.default.fileExists(atPath: box.paths.stateDirectory.path))
        #expect(try ConfigStore(paths: box.paths).readRaw() == nil)
    }

    /// Roadmap 3: undo several changes back to a chosen one.
    @Test func undoBackToAnOlderChange() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(RouterConfig(groups: ["pdf": "com.apple.Preview"]))
        let afterFirst = try box.entries()
        _ = try engine.apply(RouterConfig(groups: ["pdf": "com.apple.Preview", "config": "dev.zed.Zed"]))
        var third = RouterConfig(groups: ["pdf": "com.apple.Preview", "config": "dev.zed.Zed"])
        third.binaryAction = .editor
        _ = try engine.apply(third)

        let history = try engine.history()
        #expect(history.count == 3)
        let second = history[1].id
        let toUndo = try engine.recordsToUndo(backTo: second).map(\.id)
        #expect(toUndo == [history[0].id, second])
        // A stale list is refused.
        #expect(throws: EngineError.self) { try engine.undoBack(to: second, shown: [second]) }
        _ = try engine.undoBack(to: second, shown: toUndo)
        #expect(try box.entries() == afterFirst)
        #expect(try ConfigStore(paths: box.paths).load() == RouterConfig(groups: ["pdf": "com.apple.Preview"]))
        #expect(try engine.history().filter { !$0.isUndone }.count == 1)
    }

    @Test func oldRecordsStillLoadAsComplete() throws {
        let box = try Sandbox()
        let old = """
            [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","date":"2026-12-26T11:30:32Z","snapshotID":"s",
              "note":"apply","changes":[],"managedAfter":[],"hadConfig":false}]
            """
        try FileManager.default.createDirectory(at: box.paths.stateDirectory, withIntermediateDirectories: true)
        try Data(old.utf8).write(to: box.paths.journalFile)
        let r = try #require(try JournalStore(paths: box.paths).load().first)
        #expect(r.isComplete && !r.needsRecovery)
    }
}
