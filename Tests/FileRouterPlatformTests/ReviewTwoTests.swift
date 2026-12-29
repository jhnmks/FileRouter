import FileRouterCore
import Foundation
import Testing

@testable import FileRouterPlatform

/// Review 2 (docs/audit-review-2.md): uninstall, undo and the moved-app repair. Everything runs in
/// a sandbox with stubbed macOS calls.
@Suite struct UninstallReviewTests {
    let scheme = HandlerEntry(raw: ["LSHandlerURLScheme": .string("https"), LSKeys.roleAll: .string("com.apple.safari")])
    let zed = RouterConfig(groups: ["config": "dev.zed.Zed"])
    var json: HandlerKey { TypeResolver.key(for: "json")! }

    func saved(_ box: Sandbox) throws -> RouterConfig { try ConfigStore(paths: box.paths).load() }

    func uninstall(_ engine: Engine, deleteData: Bool = false) throws -> Engine.UninstallReport {
        try engine.prepareUninstall(approved: try engine.planRelease(), deleteData: deleteData)
    }

    /// C1: the chosen app is also macOS's own choice, so the type opens there after release too.
    @Test func chosenAppIsMacOSsDefault() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        let textEdit = RouterConfig(groups: ["config": "com.apple.TextEdit"])
        _ = try engine.apply(textEdit)
        let report = try uninstall(engine)
        #expect(try box.entries() == [scheme])
        #expect(try saved(box) == textEdit)
        #expect(report.keptConfig != nil)
    }

    /// C1: the app used before FileRouter was deleted; macOS opens another one. A note, not a failure.
    @Test func originalAppWasDeleted() throws {
        let box = try Sandbox()
        let gone = HandlerEntry.make(json, roleAll: "gone.app")
        try box.seed([scheme, gone])
        let engine = box.engine()
        _ = try engine.apply(zed)
        box.deletedApps = ["gone.app"]
        let report = try uninstall(engine)
        #expect(Planner.matches(json, in: try box.entries()) == [gone])
        #expect(report.notes.contains { $0.key == json })
        #expect(try saved(box) == zed)
    }

    /// H3: a failed restart is retried exactly once, and the app isn't reported removed before it.
    @Test func failedRestartThenRetry() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(zed)
        let before = box.restarts
        box.failRestart = true
        #expect(throws: EngineError.self) { try uninstall(engine) }
        #expect(try engine.pendingRecord()?.needsRestart == true)
        // Uninstalling again refuses until the unfinished release is finished.
        #expect(throws: EngineError.self) { try uninstall(engine) }
        _ = try engine.finishPending()
        #expect(box.restarts - before == 1)
        _ = try uninstall(engine)
        #expect(box.restarts - before == 1)
        #expect(try box.entries() == [scheme])
        #expect(try saved(box) == zed)
    }

    /// M1: a settings file with a mistake doesn't block uninstalling, and isn't touched.
    @Test func brokenSettingsFile() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(zed)
        let broken = "{ \"groups\": { \"config\": \"dev.zed.Zed\", }"
        try box.writeConfig(broken)
        _ = try uninstall(engine)
        #expect(try box.entries() == [scheme])
        #expect(String(decoding: try Data(contentsOf: box.paths.configFile), as: UTF8.self) == broken)
    }

    /// M16: deleting data removes only the link to a dotfiles file, so the next install starts fresh.
    @Test func linkedSettingsFile() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        let real = box.home.appending(path: "dotfiles/filerouter.json")
        try FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: box.paths.configFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(zed).write(to: real)
        try FileManager.default.createSymbolicLink(at: box.paths.configFile, withDestinationURL: real)
        _ = try engine.apply(zed)
        let report = try uninstall(engine, deleteData: true)
        #expect(FileManager.default.fileExists(atPath: real.path))
        #expect(report.linkedConfig?.standardizedFileURL.path == real.standardizedFileURL.path)
        #expect(try ConfigStore(paths: box.paths).readRaw() == nil)
        #expect(!FileManager.default.fileExists(atPath: box.paths.stateDirectory.path))
    }

    /// M16: Start Over with a linked file keeps the dotfiles file and can run twice.
    @Test func startOverWithALink() throws {
        let box = try Sandbox()
        let real = box.home.appending(path: "dotfiles/filerouter.json")
        try FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: box.paths.configFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ broken".utf8).write(to: real)
        try FileManager.default.createSymbolicLink(at: box.paths.configFile, withDestinationURL: real)
        let store = ConfigStore(paths: box.paths)
        let first = try store.backupAndRemove()
        #expect(first.backup != nil)
        #expect(first.linkedFile != nil)
        #expect(FileManager.default.fileExists(atPath: real.path))
        #expect(try store.readRaw() == nil)
        // A dead link is removed too, and a second Start Over doesn't fail.
        try FileManager.default.createSymbolicLink(
            at: box.paths.configFile, withDestinationURL: box.home.appending(path: "nowhere.json"))
        let second = try store.backupAndRemove()
        #expect(second.backup == nil)
        #expect(try store.readRaw() == nil)
    }

    /// H1: an unfinished apply blocks a new apply and uninstall; after finishing, nothing FileRouter
    /// wrote remains.
    @Test func unfinishedApplyThenUninstall() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(RouterConfig(groups: ["text": "a.one"]))
        let dir = box.paths.configFile.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        #expect(throws: (any Error).self) { try engine.apply(RouterConfig(groups: ["text": "a.one", "config": "dev.zed.Zed"])) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        #expect(try engine.pendingRecord() != nil)
        #expect(throws: EngineError.self) { try engine.apply(RouterConfig(groups: ["pdf": "com.apple.Preview"])) }
        #expect(throws: EngineError.self) { try uninstall(engine) }
        _ = try engine.finishPending()
        _ = try uninstall(engine)
        #expect(try box.entries() == [scheme])
        #expect(try engine.pendingRecord() == nil)
    }

    /// H4: a helper entry FileRouter lost track of goes back to macOS's choice.
    @Test func helperEntryNotInTheList() throws {
        let box = try Sandbox()
        try box.seed([scheme, HandlerEntry.make(Desired.noExtensionKey, roleAll: Identity.helperBundleID)])
        let engine = box.engine()
        let plan = try engine.planRelease()
        #expect(plan.leftovers == [Desired.noExtensionKey])
        _ = try engine.prepareUninstall(approved: plan, deleteData: false)
        #expect(try box.entries() == [scheme])
    }

    /// H2: apply, uninstall, apply, undo keeps the choices.
    @Test func uninstallApplyUndoKeepsChoices() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(zed)
        _ = try uninstall(engine)
        _ = try engine.apply(try saved(box))
        let report = try engine.undo()
        #expect(try saved(box) == zed)
        #expect(report.configBackup == nil)
        #expect(try box.entries() == [scheme])
    }

    /// H2 for users coming from 1.3: its uninstall left the emptied choices as "last applied".
    @Test func leftoverFrom13Uninstall() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(zed)
        let original = try Data(contentsOf: box.paths.configFile)
        _ = try engine.apply(Engine.releasingAll(zed))  // what 1.3 did
        try original.write(to: box.paths.configFile)     // and then put the file back
        _ = try engine.apply(try saved(box))
        _ = try engine.undo()
        #expect(try saved(box) == zed)
    }

    /// C2 step 4: choices 1.3 cleared are offered back, without changing any file type.
    @Test func clearedChoicesCanBeRestored() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(zed)
        _ = try engine.apply(Engine.releasingAll(zed))
        let cleared = try #require(engine.clearedChoices())
        #expect(cleared.choices == zed)
        let entries = try box.entries()
        let backup = try engine.restoreClearedChoices(cleared)
        #expect(backup != nil)
        #expect(try saved(box) == zed)
        #expect(try box.entries() == entries)
        #expect(engine.clearedChoices() == nil)
    }

    /// L15: every helper macOS knows is forgotten, not only this copy's.
    @Test func uninstallForgetsEveryHelper() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let mine = URL(fileURLWithPath: "/Applications/FileRouter.app/Contents/Helpers/FileRouter Helper.app")
        let other = URL(fileURLWithPath: "/Users/Shared/FileRouter.app/Contents/Helpers/FileRouter Helper.app")
        box.register(other)
        let report = try uninstall(box.engine(helper: mine))
        #expect(report.helperForgotten)
        #expect(Set(box.unregistered.map(\.path)) == [mine.path, other.path])
    }
}

/// C2 and D1: what `filerouter prepare-uninstall` tells Homebrew. Exit 0 means "safe to delete".
@Suite struct UninstallVerdictTests {
    let scheme = HandlerEntry(raw: ["LSHandlerURLScheme": .string("https"), LSKeys.roleAll: .string("com.apple.safari")])
    let helperEntry = HandlerEntry.make(Desired.noExtensionKey, roleAll: Identity.helperBundleID)

    func verdict(_ engine: Engine) -> Engine.UninstallVerdict {
        engine.uninstallVerdict { try engine.prepareUninstall(approved: try engine.planRelease(), deleteData: false) }
    }

    @Test func allReleased() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(RouterConfig(groups: ["config": "dev.zed.Zed"]))
        #expect(verdict(engine).exitCode == 0)
        #expect(try box.entries() == [scheme])
    }

    @Test func nothingToRelease() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        #expect(verdict(box.engine()).exitCode == 0)
    }

    @Test func helperStillInUse() throws {
        let box = try Sandbox()
        try box.seed([scheme, helperEntry])
        let engine = box.engine()
        box.failRestart = true
        // Written, but LaunchServices wasn't restarted: macOS still uses the helper.
        let v = verdict(engine)
        #expect(v.exitCode == 1)
    }

    @Test func settingsLocked() throws {
        let box = try Sandbox()
        try box.seed([scheme, helperEntry])
        let engine = box.engine()
        let held = try WriteLock(paths: box.paths)
        defer { withExtendedLifetime(held) {} }
        #expect(verdict(engine).exitCode == 1)
        // Nothing uses the helper: safe to delete even though nothing could run.
        try box.seed([scheme])
        if case .safeAnyway = verdict(engine) {} else { Issue.record("expected safeAnyway") }
        #expect(throws: LockError.self) { try engine.waitingForLock(upTo: 0.2) { try WriteLock(paths: box.paths) } }
    }

    @Test func settingsFileBroken() throws {
        let box = try Sandbox()
        try box.seed([scheme, helperEntry])
        try box.writeConfig("{ nope")
        let engine = box.engine()
        if case .done = verdict(engine) {} else { Issue.record("expected done") }
        #expect(try box.entries() == [scheme])
    }

    @Test func cancelled() throws {
        let box = try Sandbox()
        let v = box.engine().uninstallVerdict { throw Engine.UninstallCancelled() }
        #expect(v.exitCode == 1)
    }
}

@Suite struct UndoReviewTests {
    let scheme = HandlerEntry(raw: ["LSHandlerURLScheme": .string("https"), LSKeys.roleAll: .string("com.apple.safari")])
    func config(_ app: String) -> RouterConfig { RouterConfig(groups: ["config": app]) }
    var json: HandlerKey { TypeResolver.key(for: "json")! }

    func undoAll(_ engine: Engine) throws -> UndoReport {
        let ids = try engine.recordsToUndo(backTo: try #require(try engine.history().last).id).map(\.id)
        return try engine.undoBack(to: try #require(ids.last), shown: ids)
    }

    /// H3: an undo whose restart failed restarts exactly once when retried.
    @Test func failedRestartThenRetry() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(config("dev.zed.Zed"))
        let before = box.restarts
        box.failRestart = true
        #expect(throws: EngineError.self) { try engine.undo() }
        #expect(try engine.pendingRecord()?.needsRestart == true)
        _ = try engine.undo()
        #expect(box.restarts - before == 1)
        #expect(try engine.pendingRecord() == nil)
        #expect(try box.entries() == [scheme])
    }

    /// M10: one restart and one row per type, however many changes are undone.
    @Test func undoBackRestartsOnce() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        for app in ["a.one", "a.two", "a.three", "a.four", "a.five"] { _ = try engine.apply(config(app)) }
        let before = box.restarts
        let report = try undoAll(engine)
        #expect(box.restarts - before == 1)
        #expect(report.records == 5)
        #expect(report.reverted.count == Set(report.reverted.map(\.key)).count)
        #expect(Set(report.verifications.map(\.id)).count == report.verifications.count)
        #expect(try box.entries() == [scheme])
    }

    /// M10: undoing more changes than snapshots are kept doesn't push the earlier snapshots out.
    @Test func undoBackSavesOneSnapshot() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        for i in 0..<22 { _ = try engine.apply(config("a.app\(i)")) }
        let store = SnapshotStore(paths: box.paths)
        let before = Set(try store.list())
        _ = try undoAll(engine)
        let kept = before.intersection(try store.list())
        #expect(kept.count >= before.count - 1)
    }

    /// The conflict rules hold as if each change were undone one at a time.
    @Test func undoBackWithAConflict() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(config("dev.zed.Zed"))
        let outside = HandlerEntry.make(json, roleAll: "other.app")
        try box.seed(try box.entries().map { $0.key == json ? outside : $0 })
        _ = try engine.apply(RouterConfig(groups: ["config": "dev.zed.Zed", "pdf": "com.apple.Preview"]))
        let report = try undoAll(engine)
        #expect(report.conflicts.map(\.key) == [json])
        #expect(Planner.matches(json, in: try box.entries()) == [outside])
        #expect(try box.entries().filter { $0.key != json } == [scheme])
    }

    /// M11: if Undo Back to Here stops (a failed restart), finishing completes every change in it.
    @Test func undoBackFailureIsFinishedAsOne() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(config("a.one"))
        _ = try engine.apply(config("a.two"))
        box.failRestart = true
        #expect(throws: EngineError.self) { try undoAll(engine) }
        let finished = try engine.finishPending()
        guard case .undone(let report)? = finished else { Issue.record("expected an undo"); return }
        #expect(report.records == 2)
        #expect(try engine.history().allSatisfy(\.isUndone))
        #expect(try box.entries() == [scheme])
    }

    /// M13: undoing a lock-in (the app was already macOS's choice) succeeds without failures.
    @Test func undoOfALockIn() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(config("com.apple.TextEdit"))
        let report = try engine.undo()
        #expect(report.failures.isEmpty)
        #expect(try box.entries() == [scheme])
    }

    /// L12: after an undo with a conflict there's nothing left to review.
    @Test func conflictDoesNotLeaveAnEmptyReview() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(config("dev.zed.Zed"))
        try box.seed(try box.entries().map { $0.key == json ? HandlerEntry.make(json, roleAll: "other.app") : $0 })
        let report = try engine.undo()
        #expect(report.conflicts.count == 1)
        #expect(try engine.plan(try ConfigStore(paths: box.paths).load()).isEmpty)
    }

    /// L13: finishing an interrupted snapshot restore keeps the last applied choices.
    @Test func finishingARestoreKeepsAppliedChoices() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(config("dev.zed.Zed"))
        let snap = try #require(try SnapshotStore(paths: box.paths).list().first)
        box.failRestart = true
        _ = try? engine.restoreSnapshot(snap, shown: try box.entries())
        _ = try engine.finishPending()
        #expect(FileManager.default.fileExists(atPath: box.paths.appliedConfigFile.path))
    }

    /// L14: undoing a restore puts the same ownership list back.
    @Test func undoingARestoreKeepsOwnership() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine()
        _ = try engine.apply(config("dev.zed.Zed"))
        let owned = try engine.ownership()
        let snap = try #require(try SnapshotStore(paths: box.paths).list().first)
        _ = try engine.restoreSnapshot(snap, shown: try box.entries())
        _ = try engine.undo()
        #expect(try engine.ownership() == owned)
    }

    /// Putting back a helper entry first makes sure macOS knows the helper in this copy.
    @Test func undoNeedsTheHelper() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine(helper: nil)
        let helperEntry = HandlerEntry.make(Desired.noExtensionKey, roleAll: Identity.helperBundleID)
        try box.seed([scheme, helperEntry])
        _ = try engine.prepareUninstall(approved: try engine.planRelease(), deleteData: false)
        #expect(throws: EngineError.self) { try engine.undo() }
        #expect(try box.entries() == [scheme])
    }
}

@Suite struct HelperLocationTests {
    /// H5: only .ts uses the helper and the registered one is elsewhere: the repair runs.
    @Test func onlyTsUsesTheHelper() throws {
        let box = try Sandbox()
        let ts = try #require(TypeResolver.key(for: "ts"))
        try box.seed([HandlerEntry.make(ts, roleAll: Identity.helperBundleID)])
        let engine = box.engine(helper: URL(fileURLWithPath: "/Applications/FileRouter.app/Contents/Helpers/FileRouter Helper.app"))
        #expect(engine.repairHelperIfMoved() == .reregistered(previous: nil, types: [ts]))
    }

    /// H6, D5: another copy that is still there isn't taken over unless the user agrees.
    @Test func secondCopyNeedsConsent() throws {
        let box = try Sandbox()
        try box.seed([HandlerEntry.make(Desired.noExtensionKey, roleAll: Identity.helperBundleID)])
        // A path that exists and stays: stands in for the copy in Applications.
        let installed = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        box.register(installed)
        let build = URL(fileURLWithPath: "/Users/Shared/build/FileRouter.app/Contents/Helpers/FileRouter Helper.app")
        let engine = box.engine(helper: build)
        guard case .otherCopy = engine.repairHelperIfMoved() else { Issue.record("expected otherCopy"); return }
        #expect(engine.helperStatus().registered == installed)
        #expect(engine.repairHelperIfMoved(takeOver: true) == .reregistered(previous: installed, types: [Desired.noExtensionKey]))
    }

    /// H6: a registered copy that is gone (or in the Trash) is replaced without asking.
    @Test func goneCopyIsReplaced() throws {
        let box = try Sandbox()
        try box.seed([HandlerEntry.make(Desired.noExtensionKey, roleAll: Identity.helperBundleID)])
        box.register(URL(fileURLWithPath: "/Applications/Gone.app/Contents/Helpers/FileRouter Helper.app"))
        let mine = URL(fileURLWithPath: "/Applications/FileRouter.app/Contents/Helpers/FileRouter Helper.app")
        guard case .reregistered = box.engine(helper: mine).repairHelperIfMoved() else {
            Issue.record("expected reregistered"); return
        }
    }

    /// H6: "accepted" isn't enough; macOS must use this copy afterwards.
    @Test func registrationWithoutEffect() throws {
        let box = try Sandbox()
        try box.seed([HandlerEntry.make(Desired.noExtensionKey, roleAll: Identity.helperBundleID)])
        box.registrationHasNoEffect = true
        let mine = URL(fileURLWithPath: "/Applications/FileRouter.app/Contents/Helpers/FileRouter Helper.app")
        guard case .failed = box.engine(helper: mine).repairHelperIfMoved() else { Issue.record("expected failed"); return }
    }

    /// H6: temporary places and the Trash never count as a lasting location.
    @Test func temporaryPlaces() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let temporary = [
            "/tmp/FileRouter.app", "/private/tmp/FileRouter.app", "/var/folders/ab/cd/T/FileRouter.app",
            "/private/var/folders/ab/cd/T/FileRouter.app", NSTemporaryDirectory() + "FileRouter.app",
            home + "/.Trash/FileRouter.app", "/Volumes/Disk/.Trashes/501/FileRouter.app",
            "/private/var/folders/ab/cd/T/AppTranslocation/X/d/FileRouter.app",
        ]
        for path in temporary { #expect(!Engine.isLastingLocation(URL(fileURLWithPath: path)), "\(path)") }
        #expect(Engine.isLastingLocation(URL(fileURLWithPath: "/Applications/FileRouter.app")))
        #expect(Engine.isLastingLocation(URL(fileURLWithPath: home + "/Applications/FileRouter.app")))
    }
}

@Suite struct SmartRoutePlanTests {
    let scheme = HandlerEntry(raw: ["LSHandlerURLScheme": .string("https"), LSKeys.roleAll: .string("com.apple.safari")])

    /// M7: the Source Code app is missing, so .ts is left alone like the other code types.
    @Test func missingSourceCodeApp() throws {
        let box = try Sandbox()
        let engine = box.engine()
        let ts = try #require(TypeResolver.key(for: "ts"))
        let inputs = Engine.Inputs(
            current: [scheme], ownership: [:], configFile: nil, appliedConfig: nil, installed: ["gone.app": false])
        let plan = try engine.plan(RouterConfig(groups: ["code": "gone.app"]), inputs: inputs)
        #expect(plan.frozen[ts] == "gone.app")
        #expect(!plan.changes.contains { $0.key == ts })
        #expect(!plan.needsHelper)
    }

    /// M9: the helper can't be set up, so only its types wait; the rest is applied.
    @Test func sourceCodeWithoutAHelper() throws {
        let box = try Sandbox()
        try box.seed([scheme])
        let engine = box.engine(helper: nil)
        let ts = try #require(TypeResolver.key(for: "ts"))
        let report = try engine.apply(RouterConfig(groups: ["code": "dev.zed.Zed"]))
        #expect(report.helperSkipped == [ts])
        #expect(report.helperProblem != nil)
        #expect(!report.changes.isEmpty)
        #expect(Planner.matches(ts, in: try box.entries()).isEmpty)
        #expect(try box.entries().contains { $0.roleAll == "dev.zed.zed" })
    }
}

@Suite struct ErrorTextTests {
    /// M2, B8: FileRouter's errors read the same everywhere, and an empty list still reads well.
    @Test func errorsExplainThemselves() {
        let e: Error = Engine.UninstallError.stillUsesHelper([".pdf"])
        #expect(e.localizedDescription.hasPrefix(".pdf still open"))
        #expect(plainDescription(Engine.UninstallError.stillUsesHelper([])).hasPrefix("Some file types"))
        #expect(plainDescription(LockError.busy) == LockError.busy.description)
    }
}
