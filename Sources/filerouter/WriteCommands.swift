import FileRouterCore
import FileRouterPlatform
import Foundation

enum WriteCommands {

    /// Emergency: writes a whole snapshot's LSHandlers back. Overwrites changes made since.
    /// Asks first, then locks and re-reads; refuses if anything changed while waiting.
    static func restore(id: String, yes: Bool) throws {
        if id == SnapshotStore.initialID { return try restoreInitial(yes: yes) }
        let target = try SnapshotStore().load(id)
        let current = try HandlerStore().readFromDisk()

        print("restore snapshot \(id) (\(target.createdAt)) over the current LSHandlers.")
        print("this overwrites EVERY change made since then, including by other apps:")
        printDiff(current, target.entries, labelA: "current (will be removed)", labelB: "snapshot (will be added)")
        guard current != target.entries else { return print("already identical") }
        guard try confirm("Restore?", yes: yes) else { return print("cancelled") }

        let result = try ApplyCommands.engine().restoreSnapshot(id, shown: current)
        if result.isExact {
            ok("written and read back")
        } else {
            reportCommit(result)
            throw CLIError("the settings on disk differ from the snapshot after writing")
        }
        ok("lsd restarted")
    }

    /// Conflict-safe: every type FileRouter manages goes back to how it was just before FileRouter
    /// took it over, unless another app changed it since. Clears your choices in the settings file.
    static func restoreInitial(yes: Bool) throws {
        let engine = ApplyCommands.engine()
        var config = try ConfigStore().load()
        config.groups = [:]
        config.overrides = [:]
        config.excluded = []
        let planned = try engine.plan(config)
        guard !planned.isEmpty else { return print("FileRouter manages nothing; nothing to restore") }
        print("every type FileRouter manages goes back to how it was before FileRouter.")
        print("types another app changed since are left alone. your category choices are cleared.")
        let actual = engine.actualApps(for: Array(Set(planned.changes.flatMap { planned.extensions(for: $0.key) })))
        ApplyCommands.printPlan(config, actual, planned)
        guard try confirm("Restore?", yes: yes) else { return print("cancelled") }
        let report = try engine.apply(config, approved: planned) { print("-> \($0)") }
        ok("restored \(report.changes.count) type(s); \(report.skippedReleases.count) left alone")
        if !report.succeeded { throw CLIError("some types didn't go back; run `filerouter status`") }
    }

    static func reportCommit(_ r: CommitResult) {
        if r.isExact {
            ok("written; disk matches exactly")
        } else {
            warn("disk differs from what was written (lsd may have written at the same time):")
            for e in r.missing { print("   missing:    \(e)") }
            for e in r.unexpected { print("   unexpected: \(e)") }
        }
    }
}
