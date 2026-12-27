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
        let exts = engine.desired(config).extensions.values.flatMap { $0 }
        let actual = engine.actualApps(for: Array(Set(exts)))
        return (config, actual, try engine.plan(config, actual: actual))
    }

    static func describeChange(_ c: Change, _ planned: PlannedApply, actual: [String: String]) -> String {
        let exts = planned.desired.extensions[c.key]
        let label = exts.map { $0.map { $0.isEmpty ? "(no extension)" : ".\($0)" }.joined(separator: " ") }
            ?? TypeResolver.label(for: c.key)
        let to = c.after.first?.roleAll ?? "macOS default"
        let changing = exts?.first { actual[$0] != c.after.first?.roleAll } ?? exts?.first
        let from = changing.flatMap { actual[$0] } ?? "macOS default"
        if planned.desired.handlers[c.key] == nil { return "\(label): \(from) -> \(to)  (no longer managed)" }
        if from == to { return "\(label): \(to)  (already opens there; lock in)" }
        return "\(label): \(from) -> \(to)"
    }

    static func plan() throws {
        let engine = engine()
        let (config, actual, planned) = try loadPlan(engine)
        print("config: \(Paths().configFile.path)")
        print("groups: \(config.groups.isEmpty ? "none set" : config.groups.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))")
        if planned.changes.isEmpty { return print("nothing to change") }
        print("\(planned.changes.count) change(s):")
        for c in planned.changes { print("   \(describeChange(c, planned, actual: actual))") }
        if planned.needsHelper { print("files without an extension go through FileRouter Helper -> \(config.helperEditor)") }
    }

    static func apply(yes: Bool) throws {
        let engine = engine()
        let (config, actual, planned) = try loadPlan(engine)
        guard !planned.changes.isEmpty else { return print("nothing to change") }
        for c in planned.changes { print("   \(describeChange(c, planned, actual: actual))") }
        guard try confirm("Apply \(planned.changes.count) change(s)?", yes: yes) else { return print("cancelled") }
        let report = try engine.apply(config, actual: actual) { print("-> \($0)") }
        ok("snapshot \(report.snapshotID)")
        if !report.commitExact { warn("disk differed from what was written; run `filerouter status`") }
        for v in report.verifications {
            let label = v.ext.isEmpty ? "(no extension)" : ".\(v.ext)"
            if v.ok { ok("\(label) opens with \(v.expected)") } else {
                warn("\(label) opens with \(v.actual ?? "nothing"), expected \(v.expected)")
            }
        }
        if !report.failures.isEmpty { print("some changes didn't take effect; the window can ask macOS to set them") }
    }

    static func undo(yes: Bool) throws {
        let engine = engine()
        guard let preview = try engine.undoPreview() else { return print("nothing to undo") }
        print("undo \"\(preview.record.note)\" from \(preview.record.date):")
        for c in preview.plan.changes { print("   \(describe(c))") }
        for c in preview.plan.conflicts { warn("\(c.key) was changed by something else since; it will be left alone") }
        guard try confirm("Undo?", yes: yes) else { return print("cancelled") }
        let report = try engine.undo { print("-> \($0)") }
        ok("reverted \(report.reverted.count) key(s), skipped \(report.conflicts.count)")
    }

    static func groups() {
        let config = (try? ConfigStore().load()) ?? RouterConfig()
        for g in Catalog.groups {
            print("\(g.title) [\(g.id)]\(config.groups[g.id].map { " -> \($0)" } ?? "")")
            for ext in config.extensions(of: g) {
                let r = TypeResolver.resolve(ext)
                let note = Catalog.warnings[ext].map { "  ! \($0)" } ?? ""
                print("   .\(ext.padding(toLength: 10, withPad: " ", startingAt: 0)) \(r?.uti ?? "?")\(r?.isDynamic == true ? " (by extension)" : "")\(note)")
            }
        }
    }
}
