import FileRouterCore
import FileRouterPlatform
import Foundation

enum ReadCommands {
    static func status() throws {
        let paths = Paths()
        let store = HandlerStore(paths: paths)

        heading("System")
        print("   macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        print("   preferences: \(paths.lsPreferencesFile.path)")

        let disk = try store.readFromDisk()
        let byType = disk.filter { if case .contentType? = $0.key { true } else { false } }
        let byTag = disk.filter { if case .tag? = $0.key { true } else { false } }
        heading("LSHandlers (from disk)")
        print("   \(disk.count) entries: \(byType.count) by content type, \(byTag.count) by tag, "
            + "\(disk.count - byType.count - byTag.count) other (URL schemes etc.)")

        heading("Disk vs CFPreferences cache")
        let cache = try store.readFromCache()
        let d = EntryDiff.compare(disk, cache)
        if d.onlyInA.isEmpty && d.onlyInB.isEmpty {
            ok("identical (\(cache.count) entries)")
        } else {
            warn("differ: \(d.onlyInA.count) only on disk, \(d.onlyInB.count) only in cache")
            printDiff(disk, cache, labelA: "disk", labelB: "cache")
        }

        heading("Files with no extension (public.data)")
        let dataEntries = Planner.matches(.type("public.data"), in: disk)
        if dataEntries.isEmpty {
            print("   entry: none (macOS default)")
        } else {
            for e in dataEntries { print("   entry: \(e)") }
        }
        let probe = try Probes.url(for: "")
        print("   a double-click opens: \(LaunchServicesControl.defaultAppBundleID(forFile: probe) ?? "nothing")")

        heading("FileRouter state (\(paths.stateDirectory.path))")
        let ours = disk.filter { $0.roles.values.contains { $0.hasPrefix(Identity.appBundleID) } }
        print("   entries pointing to FileRouter: \(ours.count)")
        print("   types managed: \((try? OwnershipStore(paths: paths).load().count) ?? 0)")
        let snaps = try SnapshotStore(paths: paths).list()
        print("   snapshots: \(snaps.count)\(snaps.contains(SnapshotStore.initialID) ? " (initial kept)" : "")")
        let journal = JournalStore(paths: paths)
        let records = try journal.load()
        print("   undo history: \(records.count) records, \(records.filter { !$0.isUndone }.count) not undone")
        let damaged = try journal.damagedCount()
        if damaged > 0 { warn("\(damaged) damaged record(s) in the undo history are skipped") }
        if let pending = records.last(where: \.needsRecovery) {
            warn("the change from \(pending.date) didn't finish. Run `filerouter finish` or `filerouter undo`.")
        }
        print("   types using FileRouter Helper: \(Identity.keysUsingHelper(disk).map { TypeResolver.label(for: $0) }.joined(separator: ", ").nonEmpty ?? "none")")
        if let cleared = ApplyCommands.engine().clearedChoices() {
            warn("your choices were cleared on \(cleared.record.date) (by Stop Managing All Types, or by FileRouter 1.3 while uninstalling). Open FileRouter to restore them.")
        }
    }

    static func list(filter: String?) throws {
        let entries = try HandlerStore().readFromDisk()
        let f = filter?.lowercased()
        for (i, e) in entries.enumerated() where f == nil || e.description.lowercased().contains(f!) {
            print("\(String(i).padding(toLength: 4, withPad: " ", startingAt: 0)) \(e)")
        }
    }

    static func snapshot(note: String?) throws {
        let entries = try HandlerStore().readFromDisk()
        let s = try SnapshotStore().save(entries, note: note ?? "manual", createInitial: false)
        print("saved snapshot \(s.id) (\(s.entries.count) entries, read back ok)")
    }

    static func snapshots() throws {
        let store = SnapshotStore()
        for id in try store.list() {
            let s = try store.load(id)
            print("\(id.padding(toLength: 22, withPad: " ", startingAt: 0)) \(s.entries.count) entries  \(s.note)")
        }
    }

    static func why(_ path: String) throws {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else { throw CLIError("no such file: \(path)") }
        let info = LaunchServicesControl.describe(file: url)
        print("file:       \(url.path)")
        print("type:       \(info.contentType ?? "unknown")")
        print("supertypes: \(info.supertypes.joined(separator: ", "))")
        print("opens with: \(info.defaultApp ?? "nothing")")
    }

    static func resolve(_ path: String) {
        print(LaunchServicesControl.defaultAppBundleID(forFile: URL(fileURLWithPath: path)) ?? "-")
    }
}
