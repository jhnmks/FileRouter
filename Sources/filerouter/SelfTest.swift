import FileRouterCore
import FileRouterPlatform
import Foundation

/// Milestone 0: snapshot, add one harmless extension entry, restart lsd, check,
/// undo through the journal, check, and compare before/after entry by entry.
enum SelfTest {
    static let testExtension = "filerouter-test"
    static let testApp = "com.apple.textedit"

    static func run(yes: Bool) throws -> Bool {
        let lock = try WriteLock()
        defer { withExtendedLifetime(lock) {} }
        let store = HandlerStore()
        let key = HandlerKey.fileExtension(testExtension)
        var passed = true

        heading("1. Read LSHandlers")
        let a = try store.readFromDisk()
        ok("\(a.count) entries on disk")
        let cache = try store.readFromCache()
        if EntryDiff.compare(a, cache) == ([], []) {
            ok("CFPreferences cache matches disk")
        } else {
            warn("CFPreferences cache differs from disk (the staleness OpenWithPanel reported):")
            printDiff(a, cache, labelA: "disk", labelB: "cache")
        }
        guard Planner.matches(key, in: a).isEmpty else {
            throw CLIError(".\(testExtension) already has an entry, probably from an earlier run. "
                + "Run `filerouter undo` or inspect with `filerouter list \(testExtension)`.")
        }
        guard LaunchServicesControl.appURL(bundleID: testApp) != nil else {
            throw CLIError("\(testApp) not found")
        }

        heading("2. Snapshot A")
        let snapA = try SnapshotStore().save(a, note: "selftest before")
        ok("\(snapA.id), read back identical")

        heading("3. Plan")
        let probe = try makeProbe(named: "probe.\(testExtension)")
        let initialApp = resolveInChild(probe)
        print("   .\(testExtension) currently opens with: \(initialApp ?? "nothing")")
        let changes = Planner.plan(current: a, desired: [key: testApp])
        for c in changes { print("   \(describe(c))") }
        print("   then: restart lsd, check, undo, restart lsd, check, compare.")
        print("   other entries are not touched. public.data is not touched.")
        guard try confirm("Run the self-test?", yes: yes) else {
            print("cancelled; nothing was written")
            return false
        }

        heading("4. Write and restart lsd")
        let committer = Committer(store: store)
        let added = try committer.commit(changes)
        let record = JournalRecord(snapshotID: snapA.id, note: "selftest", changes: changes)
        try JournalStore().append(record)
        ok("journal record \(record.id)")
        WriteCommands.reportCommit(added)
        if !added.isExact { passed = false }
        try LaunchServicesControl.restartLSD()
        ok("lsd restarted")
        let (set, got, t1) = waitFor(probe) { $0 == testApp }
        if set { ok(".\(testExtension) opens with \(testApp) after \(String(format: "%.1f", t1)) s") } else {
            warn(".\(testExtension) opens with \(got ?? "nothing"), expected \(testApp) (waited 15 s)")
            passed = false
        }

        heading("5. Undo through the journal")
        let current = try store.readFromDisk()
        let undo = Undo.plan(reverting: record.changes, current: current)
        for c in undo.conflicts { warn("conflict on \(c.key); found \(c.found)") }
        guard undo.conflicts.isEmpty, !undo.changes.isEmpty else {
            throw CLIError("cannot undo cleanly. Snapshot A is \(snapA.id); "
                + "inspect with `filerouter list \(testExtension)`, then `filerouter undo` or `filerouter restore \(snapA.id)`.")
        }
        let removed = try committer.commit(undo.changes)
        WriteCommands.reportCommit(removed)
        if !removed.isExact { passed = false }
        try LaunchServicesControl.restartLSD()
        ok("lsd restarted")
        try JournalStore().markUndone(record.id)
        let (back, got2, t2) = waitFor(probe) { $0 == initialApp }
        if back { ok(".\(testExtension) back to \(initialApp ?? "nothing") after \(String(format: "%.1f", t2)) s") } else {
            warn(".\(testExtension) opens with \(got2 ?? "nothing"), expected \(initialApp ?? "nothing")")
            passed = false
        }

        heading("6. Compare A and B")
        let b = try store.readFromDisk()
        let d = EntryDiff.compare(a, b)
        if d.onlyInA.isEmpty && d.onlyInB.isEmpty {
            ok("same \(a.count) entries")
            if a == b { ok("same order") } else { warn("same entries, different order") }
        } else {
            warn("\(d.onlyInA.count) entries only in A, \(d.onlyInB.count) only in B:")
            printDiff(a, b, labelA: "A", labelB: "B")
            passed = false
        }
        let dataKey = HandlerKey.type("public.data")
        if Planner.matches(dataKey, in: a) == Planner.matches(dataKey, in: b) {
            ok("public.data untouched")
        } else {
            warn("public.data entries changed")
            passed = false
        }
        if b.contains(where: { $0.roles.values.contains("local.open-in-zed") }) {
            warn("an entry for local.open-in-zed is present")
            passed = false
        } else {
            ok("no local.open-in-zed entry")
        }

        heading(passed ? "PASS" : "FAIL")
        if !passed { print("   snapshot A: \(snapA.id)  (filerouter restore \(snapA.id) puts it back)") }
        return passed
    }
}
