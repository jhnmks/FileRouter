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

    static func describeChange(_ c: Change, _ planned: PlannedApply, actual: [String: String]) -> String {
        let exts = planned.extensions(for: c.key)
        let label = exts.isEmpty
            ? TypeResolver.label(for: c.key) : exts.map { $0.isEmpty ? "(no extension)" : ".\($0)" }.joined(separator: " ")
        let config = (try? ConfigStore().load()) ?? RouterConfig()
        let route = exts.lazy.compactMap { Catalog.smartRoutes[$0] }.first
        let s = ChangeSummary.make(
            c, extensions: exts, actual: actual, isRelease: planned.isRelease(c.key),
            helperBundleID: Identity.helperBundleID,
            helperEditor: route.map { config.groups[$0.textGroup] } ?? config.helperEditor)
        let from = s.from ?? "no app"
        var to = s.to ?? "macOS decides"
        if let route, !planned.isRelease(c.key), c.after.first?.roleAll?.lowercased() == Identity.helperBundleID {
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
        for c in planned.changes { print("   \(describeChange(c, planned, actual: actual))") }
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
        for v in report.verifications {
            let label = v.ext.isEmpty ? "(no extension)" : ".\(v.ext)"
            if v.ok { ok("\(label) opens with \(v.actual ?? "macOS's choice")") } else {
                warn("\(label) opens with \(v.actual ?? "nothing"), expected \(v.expected ?? "another app")")
            }
        }
        if !report.commitExact { throw CLIError("the settings on disk differ from what was written; run `filerouter status`") }
        if !report.failures.isEmpty { throw CLIError("\(report.failures.count) change(s) didn't take effect") }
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
        if let backup = report.configBackup { ok("your later edits to the settings file were saved to \(backup.path)") }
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
    /// helper. Your choices stay in the settings file, so applying again later restores them.
    static func prepareUninstall(yes: Bool) throws {
        let engine = engine()
        let config: RouterConfig
        do {
            config = try ConfigStore().load()
        } catch {
            throw CLIError("\(error)\nFix the settings file first, or open FileRouter and choose Uninstall FileRouter…")
        }
        let planned = try engine.plan(Engine.releasingAll(config))
        if planned.changes.isEmpty {
            print("FileRouter manages no file types; nothing to put back.")
        } else {
            print("These file types go back to how they were before FileRouter:")
            let actual = engine.actualApps(for: Array(Set(planned.changes.flatMap { planned.extensions(for: $0.key) })))
            printPlan(Engine.releasingAll(config), actual, planned)
            guard try confirm("Put them back?", yes: yes) else { return print("cancelled") }
        }
        let report = try engine.prepareUninstall(config, approved: planned, deleteData: false) { print("-> \($0)") }
        ok("\(report.apply.changes.count) file type(s) put back; \(report.apply.skippedReleases.count) left alone (changed by other apps)")
        if report.keptConfig != nil {
            ok("your choices are kept in \(Paths().configFile.path); open FileRouter and Review and Apply to set them again")
        }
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
