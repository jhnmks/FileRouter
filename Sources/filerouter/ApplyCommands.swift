import FileRouterCore
import FileRouterPlatform
import Foundation

enum ApplyCommands {
    /// The helper sits next to the CLI inside FileRouter.app/Contents/Helpers/.
    static func engine() -> Engine {
        let exe = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
        let helper = exe.deletingLastPathComponent().appending(path: "FileRouter Helper.app")
        return Engine(
            helperAppURL: FileManager.default.fileExists(atPath: helper.path) ? helper : nil,
            resolver: Resolvers.child(executable: exe))
    }

    static func loadPlan(_ engine: Engine) throws -> (RouterConfig, [String: String], PlannedApply) {
        let config = try ConfigStore().load()
        let planned = try engine.plan(config)
        let exts = planned.changes.flatMap { planned.extensions(for: $0.key) }
        let actual = engine.actualApps(for: Array(Set(exts)))
        return (config, actual, planned)
    }

    /// `config` is read once by the caller, not once per row (review 2, B12).
    static func describeChange(
        _ c: Change, _ planned: PlannedApply, actual: [String: String], config: RouterConfig
    ) -> String {
        let exts = planned.extensions(for: c.key)
        let label = TypeResolver.label(for: c.key, extensions: exts)
        let route = exts.lazy.compactMap { Catalog.smartRoutes[$0] }.first
        let s = ChangeSummary.make(
            c, extensions: exts, actual: actual, isRelease: planned.isRelease(c.key),
            helperBundleID: Identity.helperBundleID, helperEditor: Desired.helperTarget(for: exts, in: config))
        let from = s.from ?? "no app"
        var to = s.to ?? "macOS decides"
        if let route, !planned.isRelease(c.key), Identity.isHelper(c.after.first?.roleAll) {
            to += ", video -> " + (config.groups[route.videoGroup] ?? "macOS's video app") + "  (checked per file by FileRouter Helper)"
        }
        switch s.kind {
        case .release: return "\(label): \(from) -> \(to)  (no longer managed; back to how it was before FileRouter)"
        case .lockIn: return "\(label): \(to)  (already opens there; lock in)"
        case .switchApp: return "\(label): \(from) -> \(to)"
        }
    }

    static func printPlan(_ config: RouterConfig, _ actual: [String: String], _ planned: PlannedApply) {
        for issue in config.normalized().issues { warn(issue) }
        for c in planned.changes { print("   \(describeChange(c, planned, actual: actual, config: config))") }
        for key in planned.skippedReleases {
            print("   \(TypeResolver.label(for: key)): left alone, another app changed it since; no longer managed")
        }
        for (key, app) in planned.frozen.sorted(by: { $0.key < $1.key }) {
            warn("\(TypeResolver.label(for: key)): \(app) isn't installed, left as it is")
        }
        if planned.changes.isEmpty && planned.choicesChanged { print("   only your choices change; no file type changes") }
        if planned.changes.contains(where: { $0.key == Desired.noExtensionKey && !planned.isRelease($0.key) }) {
            print("files without an extension go through FileRouter Helper -> \(config.helperEditor ?? "macOS's text editor")")
        }
    }

    static func plan() throws {
        let engine = engine()
        let (config, actual, planned) = try loadPlan(engine)
        print("config: \(Paths().configFile.path)")
        print("groups: \(config.groups.isEmpty ? "none set" : config.groups.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))")
        if planned.isEmpty { return print("nothing to change") }
        print("\(planned.changes.count) change(s):")
        printPlan(config, actual, planned)
    }

    static func apply(yes: Bool) throws {
        let engine = engine()
        let (config, actual, planned) = try loadPlan(engine)
        guard !planned.isEmpty else { return print("nothing to change") }
        printPlan(config, actual, planned)
        guard try confirm("Apply \(planned.changes.count) change(s)?", yes: yes) else { return print("cancelled") }
        let report = try engine.apply(config, approved: planned) { print("-> \($0)") }
        if let id = report.snapshotID { ok("snapshot \(id)") }
        printChecks(report.verifications)
        if let problem = report.helperProblem {
            let types = report.helperSkipped.map { TypeResolver.label(for: $0) }.joined(separator: ", ")
            warn("\(types) left as they are: \(problem)")
        }
        if !report.commitExact { throw CLIError("the settings on disk differ from what was written; run `filerouter status`") }
        if !report.failures.isEmpty { throw CLIError("\(report.failures.count) change(s) didn't take effect") }
    }

    /// What opens each changed extension now. Types that went back to an earlier state are notes:
    /// macOS may pick a different app for them (for example when the earlier app was deleted).
    static func printChecks(_ checks: [Verification]) {
        for v in checks {
            let label = TypeResolver.label(ext: v.ext)
            if v.matches {
                ok("\(label) opens with \(v.actual ?? "macOS's choice")")
            } else if v.isNote {
                print("   note: \(label) is back to how it was; macOS opens it with \(v.actual ?? "nothing")")
            } else {
                warn("\(label) opens with \(v.actual ?? "nothing"), expected \(v.expected ?? "another app")")
            }
        }
    }

    static func undo(yes: Bool) throws {
        let engine = engine()
        guard let preview = try engine.undoPreview() else { return print("nothing to undo") }
        print("undo \"\(preview.record.note)\" from \(preview.record.date):")
        for c in preview.plan.changes { print("   \(describe(c))") }
        for c in preview.plan.conflicts { warn("\(c.key) was changed by something else since; it will be left alone") }
        if preview.record.hadConfig != nil { print("   your settings file goes back to how it was before") }
        guard try confirm("Undo?", yes: yes) else { return print("cancelled") }
        let report = try engine.undo(recordID: preview.record.id) { print("-> \($0)") }
        ok("reverted \(report.reverted.count) type(s), skipped \(report.conflicts.count)")
        printChecks(report.verifications)
        if let backup = report.configBackup { ok("your later edits to the settings file were saved to \(backup.path)") }
        // Review 2, M11: a write that didn't read back exactly is reported, as for apply.
        if !report.commitExact { throw CLIError("the settings on disk differ from what was written; run `filerouter status`") }
        if !report.failures.isEmpty { throw CLIError("\(report.failures.count) type(s) didn't go back") }
    }

    static func finish(yes: Bool) throws {
        let engine = engine()
        guard let record = try engine.pendingRecord() else { return print("nothing to finish") }
        let what = record.undoStartedAt != nil ? "the undo started" : "the change"
        print("\(what) on \(record.date) didn't finish.")
        guard try confirm("Finish it?", yes: yes) else { return print("cancelled") }
        _ = try engine.finishPending { print("-> \($0)") }
        ok("finished")
    }

    /// Before the app is deleted (Homebrew runs this on `brew uninstall` and `brew upgrade`):
    /// every type FileRouter manages goes back to how it was before FileRouter, and macOS forgets the
    /// helper. The settings file isn't read or changed, so your choices stay.
    ///
    /// Exit status (review 2, C2, D1): 0 = safe to delete the app; 1 = something still opens with
    /// FileRouter Helper (or that couldn't be checked), so Homebrew must stop.
    static func prepareUninstall(yes: Bool) -> Int32 {
        let engine = engine()
        let verdict = engine.uninstallVerdict {
            // The window may still be finishing an apply while Homebrew quits it.
            try engine.waitingForLock(upTo: 30) { try uninstallSteps(engine, yes: yes) }
        }
        switch verdict {
        case .done(let report):
            ok("\(report.released.count) file type(s) put back")
            if !report.skipped.isEmpty {
                ok("\(report.skipped.count) left as they are (changed by other apps since)")
            }
            printChecks(report.notes)
            if !report.helperForgotten { warn("macOS couldn't be told to forget FileRouter Helper; nothing uses it now") }
            if report.keptConfig != nil {
                ok("your choices are kept in \(Paths().configFile.path)")
                print("   After reinstalling or upgrading, open FileRouter and click Review and Apply to set them again.")
            }
        case .safeAnyway(let message):
            warn(message)
            print("No file type opens with FileRouter Helper, so FileRouter can be removed safely.")
        case .blocked(let message, let types):
            let list = types.map { TypeResolver.label(for: $0) }.joined(separator: ", ")
            FileHandle.standardError.write(Data("""
                error: \(message)
                \(types.isEmpty ? "" : "Still opening with FileRouter Helper: \(list)\n")\
                FileRouter must stay installed for now, or these files would no longer open.
                Open FileRouter, fix what it shows (or run `filerouter status`), then try again.

                """.utf8))
        case .cancelled:
            print("cancelled; nothing changed")
        }
        return verdict.exitCode
    }

    private static func uninstallSteps(_ engine: Engine, yes: Bool) throws -> Engine.UninstallReport {
        // An unfinished change is finished first, so FileRouter knows everything it set (review 2, H1).
        if let pending = try engine.pendingRecord() {
            print("A change from \(pending.date.formatted(date: .abbreviated, time: .shortened)) didn't finish.")
            guard try confirm("Finish it first?", yes: yes) else { throw Engine.UninstallCancelled() }
            _ = try engine.finishPending { print("-> \($0)") }
        }
        let plan = try engine.planRelease()
        let actual = engine.actualApps(for: Array(Set(plan.changes.flatMap { plan.extensions(for: $0.key) })))
        if plan.changes.isEmpty {
            print("FileRouter manages no file types; nothing to put back.")
        } else {
            print("These file types go back to how they were before FileRouter:")
            for c in plan.changes {
                let label = TypeResolver.label(for: c.key, extensions: plan.extensions(for: c.key))
                let from = plan.extensions(for: c.key).lazy.compactMap { actual[$0] }.first ?? "no app"
                let to = c.after.first?.roleAll ?? "macOS decides"
                let why = plan.isLeftover(c.key) ? "  (FileRouter Helper entry FileRouter had lost track of)" : ""
                print("   \(label): \(from) -> \(to)\(why)")
            }
        }
        // Review 2, L16: listed even when nothing else changes.
        for key in plan.skipped {
            print("   \(TypeResolver.label(for: key, extensions: plan.extensions(for: key))): left as it is, another app changed it since")
        }
        let question = plan.changes.isEmpty ? "Make macOS forget FileRouter Helper?" : "Put them back?"
        guard try confirm(question, yes: yes) else { throw Engine.UninstallCancelled() }
        return try engine.prepareUninstall(approved: plan, deleteData: false) { print("-> \($0)") }
    }

    static func groups() throws {
        let config = try ConfigStore().load()
        for g in Catalog.groups {
            print("\(g.title) [\(g.id)]\(config.groups[g.id].map { " -> \($0)" } ?? "")")
            for ext in config.extensions(of: g) {
                let r = TypeResolver.resolve(ext)
                let note = Catalog.warnings[ext].map { "  ! \($0)" } ?? ""
                print("   .\(ext.padding(toLength: 12, withPad: " ", startingAt: 0)) \(r?.uti ?? "?")\(r?.isDynamic == true ? " (by extension)" : "")\(note)")
            }
        }
    }
}
