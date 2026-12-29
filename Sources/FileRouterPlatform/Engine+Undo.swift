import FileRouterCore
import Foundation

extension Engine {
    public func undoPreview() throws -> UndoPreview? {
        guard let record = try journal.lastActive() else { return nil }
        let before = record.configBefore.flatMap { try? ConfigStore.decode($0) }
        let now = (try? configs.readRaw())?.flatMap { try? ConfigStore.decode($0) }
        return UndoPreview(
            record: record, plan: Undo.plan(reverting: record.changes, current: try store.readFromDisk()),
            configBefore: record.hadConfig == true ? before : (record.hadConfig == false ? RouterConfig() : nil),
            configNow: now)
    }

    /// Every record, newest first: applies, uninstalls, Ask macOS and restores, undone or not.
    public func history() throws -> [JournalRecord] { try journal.load().reversed() }

    /// The records "Undo Back to Here" would reverse: `id` and everything newer that isn't undone,
    /// newest first. Empty if `id` is already undone.
    public func recordsToUndo(backTo id: UUID) throws -> [JournalRecord] {
        let active = try journal.load().filter { !$0.isUndone }
        guard let index = active.firstIndex(where: { $0.id == id }) else { return [] }
        return active[index...].reversed()
    }

    /// Reverses `id` and every newer change as one combined change: one snapshot, one write, one
    /// lsd restart, one check (review 2, M10, M11). `shown` is the list the user confirmed; if it
    /// changed, nothing is written.
    public func undoBack(
        to id: UUID, shown: [UUID], progress: @Sendable (String) -> Void = { _ in }
    ) throws -> UndoReport {
        try checkSafe()
        let lock = try WriteLock(paths: paths)
        defer { withExtendedLifetime(lock) {} }
        let records = try recordsToUndo(backTo: id)
        guard !records.isEmpty else { throw EngineError.nothingToUndo }
        guard records.map(\.id) == shown else { throw EngineError.changedSinceReview }
        // An unfinished change outside the list must be finished first, or it would be mixed in.
        if let pending = try pendingRecord(), !shown.contains(pending.id) { throw EngineError.unfinished(pending.date) }
        return try undoLocked(records, progress: progress)
    }

    /// Reverses the newest record. `recordID` is the one the user reviewed; if a newer one exists,
    /// nothing is written. Keys something else changed since are left alone and reported.
    public func undo(recordID: UUID? = nil, progress: @Sendable (String) -> Void = { _ in }) throws -> UndoReport {
        try checkSafe()
        let lock = try WriteLock(paths: paths)
        defer { withExtendedLifetime(lock) {} }
        guard let record = try journal.lastActive() else { throw EngineError.nothingToUndo }
        if let recordID, recordID != record.id { throw EngineError.changedSinceReview }
        return try undoLocked([record], progress: progress)
    }

    /// What undoing `records` (newest first) adds up to.
    struct CombinedUndo {
        var changes: [Change] = []
        var conflicts: [Conflict] = []
        var ownership: [HandlerKey: Ownership] = [:]
        /// The settings file to put back (`.some(nil)`: remove it), and the bytes the newest of
        /// those records saved (edits made since then get a backup).
        var configTarget: Data??
        var configNewestAfter: Data??
        /// A record from before 1.2: ownership must be rebuilt from the history afterwards.
        var needsOwnershipRebuild = false
    }

    /// Undoes the records one after the other in memory, newest first, so every type ends at the
    /// oldest undone state and each record's conflict rules hold exactly as if undone one at a time.
    static func combine(_ records: [JournalRecord], current: [HandlerEntry], ownership: [HandlerKey: Ownership]) throws
        -> CombinedUndo
    {
        var out = CombinedUndo(ownership: ownership)
        var simulated = current
        var conflicts: [HandlerKey: Conflict] = [:]
        var touched: [HandlerKey] = []
        for record in records {
            let plan = Undo.plan(reverting: record.changes, current: simulated)
            simulated = try Planner.applying(plan.changes, to: simulated)
            for c in plan.conflicts where conflicts[c.key] == nil { conflicts[c.key] = c }
            for c in record.changes where !touched.contains(c.key) { touched.append(c.key) }
            if let before = record.ownershipBefore {
                let skipped = Set(plan.conflicts.map(\.key))
                for slot in before {
                    if !skipped.contains(slot.key) {
                        out.ownership[slot.key] = slot.value
                    } else if slot.value == nil {
                        // Another app changed it since, and FileRouter didn't manage it before this
                        // change: it isn't FileRouter's any more (review 2, L12).
                        out.ownership[slot.key] = nil
                    }
                }
            } else {
                out.needsOwnershipRebuild = true
            }
            if let had = record.hadConfig {
                if out.configNewestAfter == nil { out.configNewestAfter = .some(record.configAfter) }
                out.configTarget = .some(had ? record.configBefore : nil)
            }
        }
        var targets: [HandlerKey: [HandlerEntry]] = [:]
        for key in touched { targets[key] = Planner.matches(key, in: simulated) }
        out.changes = Planner.plan(current: current, targets: targets)
        out.conflicts = touched.compactMap { conflicts[$0] }
        return out
    }

    /// The records are marked undone only at the very end, so a failed undo can be retried on the
    /// same records (`finishPending` picks them up again).
    func undoLocked(_ records: [JournalRecord], progress: @Sendable (String) -> Void) throws -> UndoReport {
        let current = try store.readFromDisk()
        let combined = try Self.combine(records, current: current, ownership: try owners.load())
        let ids = Set(records.map(\.id))
        // Putting back an entry for the helper needs macOS to know the helper in this copy.
        if combined.changes.contains(where: { $0.after.contains(where: Identity.usesHelper) }) {
            _ = try ensureHelperRegistered(progress)
        }
        if !combined.changes.isEmpty {
            progress("Saving a snapshot…")
            try snapshots.save(current, note: "before undo")
        }
        try journal.updateAll(ids) { $0.undoStartedAt = $0.undoStartedAt ?? Date() }

        var attempted = false
        var exact = true
        var backup: URL?
        var failure: Error?
        do {
            if !combined.changes.isEmpty {
                progress(records.count == 1 ? "Writing settings…" : "Undoing \(records.count) changes…")
                attempted = true
                // The restart is owed as soon as anything may have been written (review 2, H3).
                try journal.updateAll(ids) { $0.needsRestart = true }
                exact = try Committer(store: store).commit(combined.changes).isExact
            }
            if let target = combined.configTarget {
                let now = try configs.readRaw()
                if now != target {
                    // Edits made after the apply are kept in a backup before the file is put back.
                    if let now, now != (combined.configNewestAfter ?? nil) { backup = try configs.backupCopy(now) }
                    try configs.restore(target)
                }
                try writeAppliedConfig(target)
            }
            try owners.save(combined.ownership)
        } catch {
            failure = error
        }
        let owed = try journal.load().contains { ids.contains($0.id) && $0.needsRestart == true }
        let restarted = attempted || owed
        if restarted {
            do {
                progress("Restarting LaunchServices…")
                try hooks.restartLSD()
                try journal.updateAll(ids) { $0.needsRestart = false }
            } catch {
                if failure == nil { failure = EngineError.restartFailed(String(describing: error)) }
            }
        }
        if let failure { throw failure }

        progress("Checking the result…")
        var extensions: [HandlerKey: [String]] = [:]
        for record in records { extensions.merge(extensionMap(record)) { old, _ in old } }
        let checks = attempted
            ? verify(combined.changes, extensions: extensions, restoring: Set(combined.changes.map(\.key))) : []
        try journal.updateAll(ids) { $0.undoneAt = Date() }
        // Records from before 1.2 have no ownership slots: rebuild ownership from the history.
        if combined.needsOwnershipRebuild, FileManager.default.fileExists(atPath: paths.ownershipFile.path) {
            try FileManager.default.removeItem(at: paths.ownershipFile)
        }
        return UndoReport(
            reverted: combined.changes, conflicts: combined.conflicts, configBackup: backup, verifications: checks,
            commitExact: exact, records: records.count)
    }
}
