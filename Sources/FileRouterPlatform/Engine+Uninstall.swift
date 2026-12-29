import FileRouterCore
import Foundation

/// What uninstalling puts back. Built from FileRouter's ownership list and the settings on disk
/// only; the settings file isn't needed, so a file with a mistake can't block it (review 2, M1).
public struct ReleasePlan: Sendable {
    public let changes: [Change]
    /// Changed by another app since FileRouter set them: left alone, no longer managed.
    public let skipped: [HandlerKey]
    /// Sent files to FileRouter Helper although FileRouter had lost track of them (after a snapshot
    /// restore, or a deleted state folder). They go back to macOS's choice (review 2, H4).
    public let leftovers: [HandlerKey]
    let ownership: [HandlerKey: Ownership]

    /// Nothing to put back and nothing to forget.
    public var isEmpty: Bool { changes.isEmpty && ownership.isEmpty }

    public func matches(_ other: ReleasePlan) -> Bool {
        changes == other.changes && skipped == other.skipped && leftovers == other.leftovers
    }

    /// The extensions that led to a type, for labels.
    public func extensions(for key: HandlerKey) -> [String] {
        if let e = ownership[key]?.extensions, !e.isEmpty { return e }
        return TypeResolver.probeExtension(for: key).map { [$0] } ?? []
    }

    public func isLeftover(_ key: HandlerKey) -> Bool { leftovers.contains(key) }
}

extension Engine {
    /// The config with nothing chosen: applying it releases every type FileRouter manages.
    public static func releasingAll(_ config: RouterConfig) -> RouterConfig {
        var c = config
        c.groups = [:]
        c.overrides = [:]
        c.excluded = []
        return c
    }

    /// Every managed type goes back to how it was just before FileRouter took it over, unless another
    /// app changed it since. An entry that names FileRouter Helper is always FileRouter's: it never
    /// stays, even if FileRouter lost track of it or it was there "before FileRouter".
    public static func planRelease(current: [HandlerEntry], ownership: [HandlerKey: Ownership]) -> ReleasePlan {
        var targets: [HandlerKey: [HandlerEntry]] = [:]
        var skipped: [HandlerKey] = []
        for (key, own) in ownership {
            let now = Planner.matches(key, in: current)
            if Planner.equivalent(now, own.written) || now.contains(where: Identity.usesHelper) {
                targets[key] = own.original.filter { !Identity.usesHelper($0) }
            } else {
                skipped.append(key)
            }
        }
        var leftovers: [HandlerKey] = []
        for key in Identity.keysUsingHelper(current) where ownership[key] == nil {
            targets[key] = Planner.matches(key, in: current).filter { !Identity.usesHelper($0) }
            leftovers.append(key)
        }
        return ReleasePlan(
            changes: Planner.plan(current: current, targets: targets), skipped: skipped.sorted(),
            leftovers: leftovers.sorted(), ownership: ownership)
    }

    public func planRelease() throws -> ReleasePlan {
        Self.planRelease(current: try store.readFromDisk(), ownership: try owners.load())
    }

    public struct UninstallReport: Sendable {
        public let released: [Change]
        public let skipped: [HandlerKey]
        public let leftovers: [HandlerKey]
        public let snapshotID: String?
        /// Types that went back on disk but where macOS opens something unexpected. Notes only.
        public let notes: [Verification]
        /// Where the settings file was kept (nil if deleted or there was none).
        public let keptConfig: URL?
        /// With "delete my data": a settings file in a dotfiles folder, left where it is.
        public let linkedConfig: URL?
        /// macOS forgot FileRouter Helper.
        public let helperForgotten: Bool
    }

    public enum UninstallError: FileRouterError {
        /// Something still sends files to FileRouter Helper, so the app must stay.
        case stillUsesHelper([String])
        case notExact

        public var description: String {
            switch self {
            case .stillUsesHelper(let labels):
                let list = labels.isEmpty ? "Some file types" : labels.joined(separator: ", ")
                return "\(list) still open with FileRouter Helper, so FileRouter wasn't removed. Open FileRouter, choose Refresh, and uninstall again. If it keeps happening, use History to undo FileRouter's changes first."
            case .notExact:
                return "The settings didn't read back exactly as written (another app may have changed them at the same moment), so FileRouter wasn't removed. Uninstall again in a moment."
            }
        }
    }

    /// Safety rule 9: every managed type goes back before the helper goes away (review 2, B1). One
    /// lock for the whole operation (M17); an unfinished change must be finished first (H1); the
    /// settings file is never rewritten (C1, H2); success is decided by the settings on disk (C1).
    /// `approved` is the release plan the user reviewed. The app moves itself to the Trash afterwards.
    public func prepareUninstall(
        approved: ReleasePlan, deleteData: Bool, progress: @Sendable (String) -> Void = { _ in }
    ) throws -> UninstallReport {
        try checkSafe()
        let report = try uninstallLocked(approved: approved, deleteData: deleteData, progress: progress)
        // Only the lock file is left; it goes once the lock is released.
        if deleteData { try? FileManager.default.removeItem(at: paths.stateDirectory) }
        return report
    }

    private func uninstallLocked(
        approved: ReleasePlan, deleteData: Bool, progress: @Sendable (String) -> Void
    ) throws -> UninstallReport {
        let lock = try WriteLock(paths: paths)
        defer { withExtendedLifetime(lock) {} }
        if let pending = try pendingRecord() { throw EngineError.unfinished(pending.date) }
        let plan = try planRelease()
        guard plan.matches(approved) else { throw EngineError.changedSinceReview }

        var snapshotID: String?
        var notes: [Verification] = []
        if !plan.isEmpty {
            if !plan.changes.isEmpty {
                progress("Saving a snapshot…")
                snapshotID = try snapshots.save(try store.readFromDisk(), note: "before uninstall").id
            }
            let touched = Set(plan.ownership.keys).union(plan.changes.map(\.key)).sorted()
            let record = JournalRecord(
                snapshotID: snapshotID ?? "", note: JournalRecord.uninstallNote, changes: plan.changes,
                managedAfter: [],
                ownershipBefore: touched.map { OwnershipSlot(key: $0, value: plan.ownership[$0]) },
                ownershipAfter: touched.map { OwnershipSlot(key: $0, value: nil) }, state: .pending)
            try journal.append(record)
            let result = try complete(record, fresh: true, progress: progress)
            guard result.exact else { throw UninstallError.notExact }
            notes = result.verifications.filter(\.isNote)
        }
        // Nothing may still send files to the helper once it's gone.
        let left = try store.readFromDisk().filter(Identity.usesHelper)
        guard left.isEmpty else {
            throw UninstallError.stillUsesHelper(left.compactMap(\.key).map { TypeResolver.label(for: $0) })
        }

        progress("Making macOS forget FileRouter Helper…")
        var helpers = [helperAppURL].compactMap { $0 }
        if let registered = hooks.registeredHelper(), !helpers.contains(where: { Self.samePath($0, registered) }) {
            helpers.append(registered)
        }
        var forgotten = true
        for helper in helpers where !hooks.unregister(helper) { forgotten = false }

        let fm = FileManager.default
        let hasConfig = configs.isLink || fm.fileExists(atPath: paths.configFile.path)
        guard deleteData else {
            return UninstallReport(
                released: plan.changes, skipped: plan.skipped, leftovers: plan.leftovers, snapshotID: snapshotID,
                notes: notes, keptConfig: hasConfig ? paths.configFile : nil, linkedConfig: nil,
                helperForgotten: forgotten)
        }
        progress("Deleting your settings and FileRouter's history…")
        // The settings file first, the history last: if anything fails in between, Undo still works
        // (review 2, M16). A linked file stays in its dotfiles folder; only the link goes.
        let linked = try configs.remove()
        let dir = paths.configFile.deletingLastPathComponent()
        if (try? fm.contentsOfDirectory(atPath: dir.path))?.isEmpty == true { try? fm.removeItem(at: dir) }
        for item in (try? fm.contentsOfDirectory(at: paths.stateDirectory, includingPropertiesForKeys: nil)) ?? []
        where item.lastPathComponent != paths.lockFile.lastPathComponent {
            try fm.removeItem(at: item)
        }
        return UninstallReport(
            released: plan.changes, skipped: plan.skipped, leftovers: plan.leftovers, snapshotID: snapshotID,
            notes: notes, keptConfig: nil, linkedConfig: linked, helperForgotten: forgotten)
    }

    // MARK: For Homebrew

    /// Thrown by a caller that asked the user and got "no".
    public struct UninstallCancelled: Error {
        public init() {}
    }

    /// What `filerouter prepare-uninstall` tells Homebrew (review 2, C2, owner decision D1).
    public enum UninstallVerdict: Sendable {
        case done(UninstallReport)
        /// Something went wrong, but nothing sends files to FileRouter Helper, so the app can go.
        case safeAnyway(String)
        /// Something still sends files to FileRouter Helper (or that can't be checked): the app
        /// must stay. `types` are the ones found.
        case blocked(String, types: [HandlerKey])
        case cancelled

        /// 0: safe to delete the app. 1: don't.
        public var exitCode: Int32 {
            switch self {
            case .done, .safeAnyway: 0
            case .blocked, .cancelled: 1
            }
        }
    }

    /// Runs `uninstall` and decides whether deleting the app is safe. A failure blocks it only if a
    /// type still sends files to the helper, or a restart of LaunchServices is still owed (macOS
    /// then still uses the old settings).
    public func uninstallVerdict(_ uninstall: () throws -> UninstallReport) -> UninstallVerdict {
        do {
            return .done(try uninstall())
        } catch is UninstallCancelled {
            return .cancelled
        } catch {
            let message = plainDescription(error)
            guard let types = try? typesUsingHelper() else {
                return .blocked(message + " FileRouter couldn't read the settings to check them.", types: [])
            }
            let owed = ((try? pendingRecord()) ?? nil)?.needsRestart == true
            if types.isEmpty && !owed { return .safeAnyway(message) }
            return .blocked(message, types: types)
        }
    }

    /// Retries while another FileRouter holds the write lock (for example the window finishing an
    /// apply while Homebrew quits it).
    public func waitingForLock<T>(upTo seconds: Double, _ work: () throws -> T) throws -> T {
        let start = Date()
        while true {
            do {
                return try work()
            } catch LockError.busy where Date().timeIntervalSince(start) < seconds {
                hooks.wait(1)
            }
        }
    }

    // MARK: Choices FileRouter 1.3 cleared

    /// FileRouter 1.3 emptied the settings file to uninstall and wrote the choices back only if
    /// everything went well. If it stopped, the choices were left empty (review 2, C2 step 4).
    /// The newest change in the history then put every type back and left no choices, and the
    /// settings file still says so. Stop Managing All looks the same, so this is only offered.
    public struct ClearedChoices: Sendable {
        public let record: JournalRecord
        public let choices: RouterConfig
    }

    public func clearedChoices() -> ClearedChoices? {
        guard let last = try? journal.lastActive(), Self.isReleaseEverything(last),
            let before = last.configBefore, let choices = try? ConfigStore.decode(before), choices.hasChoices,
            (try? owners.load())?.isEmpty == true,
            let now = try? configs.readRaw(), now == last.configAfter
        else { return nil }
        return ClearedChoices(record: last, choices: choices)
    }

    /// Writes the cleared choices back into the settings file (a copy of the file is saved first).
    /// No file type changes; the window then shows them ready to apply. Returns the backup.
    public func restoreClearedChoices(_ cleared: ClearedChoices) throws -> URL? {
        try checkSafe()
        let lock = try WriteLock(paths: paths)
        defer { withExtendedLifetime(lock) {} }
        guard let now = try configs.readRaw(), now == cleared.record.configAfter, let before = cleared.record.configBefore
        else { throw EngineError.changedSinceReview }
        let backup = try configs.backupCopy(now)
        try configs.write(before)
        // Nothing is applied now; the next apply records the restored choices as "before".
        try writeAppliedConfig(nil)
        return backup
    }
}
