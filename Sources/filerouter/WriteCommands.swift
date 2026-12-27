import FileRouterCore
import FileRouterPlatform
import Foundation

enum WriteCommands {

    /// Emergency: writes a whole snapshot's LSHandlers back. Overwrites changes made since.
    static func restore(id: String, yes: Bool) throws {
        let lock = try WriteLock()
        defer { withExtendedLifetime(lock) {} }
        let snapshots = SnapshotStore()
        let target = try snapshots.load(id)
        let store = HandlerStore()
        let current = try store.readFromDisk()

        print("restore snapshot \(id) (\(target.createdAt)) over the current LSHandlers.")
        print("this overwrites EVERY change made since then, including by other apps:")
        printDiff(current, target.entries, labelA: "current (will be removed)", labelB: "snapshot (will be added)")
        guard current != target.entries else { return print("already identical") }
        guard try confirm("Restore?", yes: yes) else { return print("cancelled") }

        let before = try snapshots.save(current, note: "before restore of \(id)")
        ok("snapshot \(before.id)")
        try store.write(target.entries)
        let back = try store.readFromDisk()
        if back == target.entries { ok("written and read back") } else {
            warn("read-back differs from snapshot:")
            printDiff(target.entries, back, labelA: "snapshot", labelB: "disk")
        }
        try LaunchServicesControl.restartLSD()
        ok("lsd restarted")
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
