import FileRouterCore
import Foundation
import UniformTypeIdentifiers

public struct PlannedApply: Sendable {
    public let changes: [Change]
    public let desired: DesiredState
    /// Types FileRouter wanted to release but another app changed since; left alone.
    public let skippedReleases: [HandlerKey]
    /// Types left untouched because their chosen app isn't installed (for .ts: the app FileRouter
    /// Helper would send it to).
    public let frozen: [HandlerKey: String]
    public let ownershipBefore: [HandlerKey: Ownership]
    public let ownershipAfter: [HandlerKey: Ownership]
    /// The config as last applied (or the file, before the first apply) and the bytes this apply saves.
    public let configBefore: Data?
    public let configAfter: Data
    /// The choices differ from the last applied ones, even if no file type changes.
    public let choicesChanged: Bool
    /// What the last applied config asked for (labels for types being released).
    public let appliedDesired: DesiredState

    /// Changes that point a type at FileRouter Helper.
    public var helperChanges: [Change] { changes.filter { Identity.isHelper(desired.handlers[$0.key]) } }
    public var needsHelper: Bool { !helperChanges.isEmpty }

    /// Nothing to write and nothing to record. Extension labels alone (missing in ownership rebuilt
    /// from older history) don't count; they're saved with the next real apply.
    public var isEmpty: Bool {
        func core(_ m: [HandlerKey: Ownership]) -> [HandlerKey: [[HandlerEntry]]] {
            m.mapValues { [$0.original, $0.written] }
        }
        return changes.isEmpty && !choicesChanged && core(ownershipBefore) == core(ownershipAfter)
    }

    /// What the user approved still holds: same changes and same config.
    public func matches(_ other: PlannedApply) -> Bool {
        changes == other.changes && configAfter == other.configAfter && skippedReleases == other.skippedReleases
    }

    /// The extensions to label and check a key with.
    public func extensions(for key: HandlerKey) -> [String] {
        if let e = desired.extensions[key], !e.isEmpty { return e }
        if let e = ownershipBefore[key]?.extensions, !e.isEmpty { return e }
        if let e = appliedDesired.extensions[key], !e.isEmpty { return e }
        return TypeResolver.probeExtension(for: key).map { [$0] } ?? []
    }

    public func isRelease(_ key: HandlerKey) -> Bool { desired.handlers[key] == nil }
}

/// What a double-click opens after a change, for one extension.
public struct Verification: Sendable, Identifiable {
    public let key: HandlerKey
    public let ext: String
    /// The app that should open it, or nil when it goes back to macOS's choice.
    public let expected: String?
    /// For releases: the app FileRouter had set.
    public let previous: String?
    public let actual: String?
    /// Puts back an earlier state (Not Set, undo, uninstall). What opens it then also depends on
    /// macOS's own choice and on apps deleted since, so a different app is only a note. Success is
    /// decided by the settings on disk (review 2, C1, M13).
    public let restoring: Bool

    public init(key: HandlerKey, ext: String, expected: String?, previous: String?, actual: String?, restoring: Bool) {
        self.key = key
        self.ext = ext
        self.expected = expected
        self.previous = previous
        self.actual = actual
        self.restoring = restoring
    }

    /// Opens as expected. Back to macOS's choice: anything but FileRouter Helper.
    public var matches: Bool {
        if let expected { return actual == expected.lowercased() }
        return !Identity.isHelper(actual)
    }

    /// Counts as a failure only for apps the user just chose.
    public var ok: Bool { restoring || matches }
    /// Restored correctly on disk, but macOS opens something else (for example: the app it had
    /// before was deleted).
    public var isNote: Bool { restoring && !matches }

    public var id: String { "\(key)|\(ext)" }
}

public struct ApplyReport: Sendable {
    public let snapshotID: String?
    public let changes: [Change]
    public let skippedReleases: [HandlerKey]
    public let verifications: [Verification]
    /// The settings file read back exactly as written.
    public let commitExact: Bool
    /// Types left as they are because FileRouter Helper couldn't be set up (review 2, M9).
    public var helperSkipped: [HandlerKey] = []
    public var helperProblem: String?

    public var failures: [Verification] { verifications.filter { !$0.ok } }
    public var notes: [Verification] { verifications.filter(\.isNote) }
    public var succeeded: Bool { commitExact && failures.isEmpty }
}

public struct UndoPreview: Sendable {
    public let record: JournalRecord
    public let plan: UndoPlan
    /// The config this undo restores, and the one in place now (for listing what changes back).
    public let configBefore: RouterConfig?
    public let configNow: RouterConfig?
}

public struct UndoReport: Sendable {
    /// One change per type: from what it was to where it went back (review 2, M10).
    public let reverted: [Change]
    public let conflicts: [Conflict]
    /// Where edits made to the config after the apply were saved before it was put back.
    public let configBackup: URL?
    public let verifications: [Verification]
    public let commitExact: Bool
    /// How many changes from the history were undone.
    public var records = 1
    public var failures: [Verification] { verifications.filter { !$0.ok } }
    public var notes: [Verification] { verifications.filter(\.isNote) }
}

public struct HelperStatus: Sendable {
    public let embedded: URL?
    public let registered: URL?

    public var isCurrent: Bool {
        guard let embedded, let registered else { return false }
        return Engine.samePath(embedded, registered)
    }
}

public enum EngineError: FileRouterError {
    case helperMissing
    case helperNotRegistered
    case nothingToUndo
    case unsafeTestSetup
    case changedSinceReview
    case forbidden(String, reason: String)
    case restartFailed(String)
    /// An earlier apply or undo stopped midway (review 2, H1).
    case unfinished(Date)

    public var description: String {
        switch self {
        case .helperMissing:
            "FileRouter Helper was not found inside FileRouter. Reinstall FileRouter in your Applications folder."
        case .helperNotRegistered:
            "macOS didn't accept FileRouter Helper. Move FileRouter to your Applications folder, open it from there, and try again."
        case .nothingToUndo: "There is nothing to undo."
        case .unsafeTestSetup:
            "Refusing to restart lsd or register the helper for a folder other than your home folder."
        case .changedSinceReview:
            "Your settings changed since you reviewed them. Nothing was written. Review the changes again."
        case .forbidden(let what, let why): "Refused to set \(what): \(why) Nothing was written."
        case .restartFailed(let why):
            "The new settings are saved, but macOS's LaunchServices couldn't be restarted (\(why)). FileRouter will try again next time it opens."
        case .unfinished(let date):
            "A change from \(date.formatted(date: .abbreviated, time: .shortened)) didn't finish. Finish or undo it first: FileRouter offers both when it opens, or run `filerouter finish`."
        }
    }

    var isHelperProblem: Bool {
        switch self {
        case .helperMissing, .helperNotRegistered: true
        default: false
        }
    }
}

/// Plans, applies, checks and undoes. Shared by the command line and the window.
///
/// An apply: lock, plan, check the plan is what was approved, register the helper if needed,
/// snapshot, save a *pending* undo record, write, save config and ownership, restart lsd,
/// check, mark the record complete. A failure after the record is saved leaves it unfinished,
/// so it can be finished or undone later (`pendingRecord`, `finishPending`).
public struct Engine: Sendable {
    public let paths: Paths
    public let helperAppURL: URL?
    public let resolver: AppResolver
    public let hooks: SystemHooks

    /// lsd saves a helper registration about 10 s after it's made.
    public var helperRegistrationWait: Double = 12
    /// How long to wait for apps the user chose to take effect.
    public var verifyTimeout: Double = 15
    /// How long to wait for types that went back to an earlier state; they're only notes.
    public var restoreCheckTimeout: Double = 3

    public init(
        paths: Paths = Paths(), helperAppURL: URL?, resolver: @escaping AppResolver, hooks: SystemHooks = .live
    ) {
        self.paths = paths
        self.helperAppURL = helperAppURL
        self.resolver = resolver
        self.hooks = hooks
    }

    var store: HandlerStore { HandlerStore(paths: paths) }
    var snapshots: SnapshotStore { SnapshotStore(paths: paths) }
    var journal: JournalStore { JournalStore(paths: paths) }
    var configs: ConfigStore { ConfigStore(paths: paths) }
    var owners: OwnershipStore { OwnershipStore(paths: paths) }

    /// A test folder with live hooks would restart the real lsd and register real apps.
    var isTestFolderWithLiveHooks: Bool { !paths.isSystem && hooks.isLive }

    func checkSafe() throws {
        if isTestFolderWithLiveHooks { throw EngineError.unsafeTestSetup }
    }

    static func samePath(_ a: URL, _ b: URL) -> Bool {
        a.resolvingSymlinksInPath().standardizedFileURL.path == b.resolvingSymlinksInPath().standardizedFileURL.path
    }

    // MARK: Reading

    /// Extension -> bundle ID (lowercased) a double-click would use now. "" = no extension.
    public func actualApps(for exts: [String]) -> [String: String] {
        let pairs = exts.compactMap { ext in (try? Probes.url(for: ext)).map { (ext, $0) } }
        let results = resolver(pairs.map(\.1))
        var out: [String: String] = [:]
        for (i, pair) in pairs.enumerated() where i < results.count {
            if let app = results[i] { out[pair.0] = app }
        }
        return out
    }

    public func helperStatus() -> HelperStatus {
        HelperStatus(embedded: helperAppURL, registered: hooks.registeredHelper())
    }

    public func ownership() throws -> [HandlerKey: Ownership] { try owners.load() }

    /// Types whose settings send files to FileRouter Helper right now.
    public func typesUsingHelper() throws -> [HandlerKey] { Identity.keysUsingHelper(try store.readFromDisk()) }

    public func desired(_ config: RouterConfig) -> DesiredState {
        Desired.build(config, helperBundleID: Identity.helperBundleID, keyFor: TypeResolver.key(for:))
    }

    /// The config as it was last applied, or nil if FileRouter hasn't recorded one yet.
    func appliedConfig() throws -> Data? {
        do {
            return try Data(contentsOf: paths.appliedConfigFile)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    func writeAppliedConfig(_ data: Data?) throws {
        if let data {
            try FileManager.default.createDirectory(at: paths.stateDirectory, withIntermediateDirectories: true)
            try data.write(to: paths.appliedConfigFile, options: .atomic)
        } else if FileManager.default.fileExists(atPath: paths.appliedConfigFile.path) {
            try FileManager.default.removeItem(at: paths.appliedConfigFile)
        }
    }

    /// Everything a plan reads from disk, loaded once. The window keeps it in memory, so a click
    /// doesn't read files on the main thread.
    public struct Inputs: Sendable {
        public let current: [HandlerEntry]
        public let ownership: [HandlerKey: Ownership]
        public let configFile: Data?
        public let appliedConfig: Data?
        /// Bundle ID (lowercased) -> installed, for the apps the config names.
        public let installed: [String: Bool]
    }

    public func loadInputs(for configs: [RouterConfig] = []) throws -> Inputs {
        var installed: [String: Bool] = [:]
        if hooks.isLive {
            let apps = Set(configs.flatMap { Array($0.groups.values) + Array($0.overrides.values) })
            for app in apps { installed[app.lowercased()] = LaunchServicesControl.appURL(bundleID: app) != nil }
        }
        let ownership = try owners.load()
        let configFile = try self.configs.readRaw()
        var applied = try appliedConfig()
        // FileRouter 1.3 left the emptied choices here after an uninstall that put the settings
        // file back. Nothing is applied after an uninstall, so read it as "nothing recorded" (review 2, H2).
        if ownership.isEmpty, let a = applied, a != configFile, let last = try journal.lastActive(),
            Self.isReleaseEverything(last), last.configAfter == a
        {
            applied = nil
        }
        return Inputs(
            current: try store.readFromDisk(), ownership: ownership, configFile: configFile, appliedConfig: applied,
            installed: installed)
    }

    /// An apply that only put types back and left no choices (Stop Managing All, or 1.3's uninstall).
    static func isReleaseEverything(_ record: JournalRecord) -> Bool {
        guard record.note == "apply", record.isComplete, let after = record.configAfter,
            let config = try? ConfigStore.decode(after)
        else { return false }
        return !config.hasChoices && (record.ownershipAfter ?? []).allSatisfy { $0.value == nil }
    }

    /// Types whose chosen app isn't installed are left exactly as they are. For a type that goes
    /// through FileRouter Helper, that's the app the helper sends it to (review 2, M7).
    private func missingApps(_ config: RouterConfig, _ desired: DesiredState, _ installed: [String: Bool])
        -> [HandlerKey: String]
    {
        var out: [HandlerKey: String] = [:]
        for (key, app) in desired.handlers where key != Desired.noExtensionKey {
            var target = app
            if Identity.isHelper(app) {
                guard let forwarded = Desired.helperTarget(for: desired.extensions[key] ?? [], in: config) else { continue }
                target = forwarded
            }
            // Apps not in the map were just picked in the window, so they exist.
            if installed[target.lowercased()] == false { out[key] = target }
        }
        return out
    }

    public func plan(_ config: RouterConfig, current: [HandlerEntry]? = nil) throws -> PlannedApply {
        var inputs = try loadInputs(for: [config])
        if let current {
            inputs = Inputs(
                current: current, ownership: inputs.ownership, configFile: inputs.configFile,
                appliedConfig: inputs.appliedConfig, installed: inputs.installed)
        }
        return try plan(config, inputs: inputs)
    }

    /// Pure: no disk access. `holding` keys are left as they are (helper types when the helper
    /// can't be set up).
    public func plan(_ config: RouterConfig, inputs: Inputs, holding: Set<HandlerKey> = []) throws -> PlannedApply {
        let current = inputs.current
        let desired = desired(config)
        let ownership = inputs.ownership
        var frozen = missingApps(config, desired, inputs.installed)
        for key in holding where frozen[key] == nil { frozen[key] = desired.handlers[key] ?? Identity.helperBundleID }
        let result = Desired.changes(
            current: current, desired: desired, ownership: ownership, frozen: Set(frozen.keys))
        var after = Desired.ownershipAfter(ownership, current: current, desired: desired, frozen: Set(frozen.keys))
        for key in result.skippedReleases { after[key] = nil }
        let fileBytes = inputs.configFile
        let before = inputs.appliedConfig ?? fileBytes
        let configAfter = try ConfigStore.encoded(config, merging: fileBytes)
        let old = before.flatMap { try? ConfigStore.decode($0) }
        let choicesChanged: Bool = {
            guard let before else { return config != RouterConfig() || fileBytes != nil }
            // Same choices in different formatting is not a change (review 2, L9).
            guard let old else { return before != configAfter }
            return old != config
        }()
        return PlannedApply(
            changes: result.changes, desired: desired, skippedReleases: result.skippedReleases, frozen: frozen,
            ownershipBefore: ownership, ownershipAfter: after, configBefore: before, configAfter: configAfter,
            choicesChanged: choicesChanged, appliedDesired: old.map(self.desired) ?? DesiredState())
    }

    // MARK: Applying

    /// `approved` is the plan the user reviewed. If the plan made now differs, nothing is written.
    public func apply(
        _ config: RouterConfig, approved: PlannedApply? = nil, progress: @Sendable (String) -> Void = { _ in }
    ) throws -> ApplyReport {
        try checkSafe()
        let lock = try WriteLock(paths: paths)
        defer { withExtendedLifetime(lock) {} }
        // A new apply on top of an unfinished one mixes up what FileRouter owns (review 2, H1).
        if let pending = try pendingRecord() { throw EngineError.unfinished(pending.date) }

        var planned = try plan(config)
        if let approved, !planned.matches(approved) { throw EngineError.changedSinceReview }
        try Self.guardWrites(planned.changes, desired: planned.desired)
        guard !planned.isEmpty else {
            return ApplyReport(snapshotID: nil, changes: [], skippedReleases: [], verifications: [], commitExact: true)
        }

        var helperSkipped: [HandlerKey] = []
        var helperProblem: String?
        if planned.needsHelper {
            do {
                if try ensureHelperRegistered(progress) {
                    // Something may have changed during the wait.
                    let again = try plan(config)
                    guard again.matches(planned) else { throw EngineError.changedSinceReview }
                    planned = again
                }
            } catch let error as EngineError where error.isHelperProblem {
                // Only the helper's types wait; everything else is applied (review 2, M9).
                helperSkipped = planned.helperChanges.map(\.key)
                helperProblem = error.description
                planned = try plan(config, inputs: try loadInputs(for: [config]), holding: Set(helperSkipped))
            }
        }

        var snapshotID: String?
        if !planned.changes.isEmpty {
            progress("Saving a snapshot…")
            snapshotID = try snapshots.save(try store.readFromDisk(), note: "before apply").id
        }
        let touched = Set(planned.ownershipBefore.keys).union(planned.ownershipAfter.keys)
            .filter { planned.ownershipBefore[$0] != planned.ownershipAfter[$0] }
            .union(planned.changes.map(\.key))
        let record = JournalRecord(
            snapshotID: snapshotID ?? "", note: "apply", changes: planned.changes,
            managedAfter: planned.ownershipAfter.keys.sorted(), hadConfig: planned.configBefore != nil,
            configBefore: planned.configBefore, configAfter: planned.configAfter,
            ownershipBefore: touched.sorted().map { OwnershipSlot(key: $0, value: planned.ownershipBefore[$0]) },
            ownershipAfter: touched.sorted().map { OwnershipSlot(key: $0, value: planned.ownershipAfter[$0]) },
            state: .pending)
        try journal.append(record)
        let result = try complete(record, fresh: true, progress: progress)
        return ApplyReport(
            snapshotID: snapshotID, changes: planned.changes, skippedReleases: planned.skippedReleases,
            verifications: result.verifications, commitExact: result.exact, helperSkipped: helperSkipped,
            helperProblem: helperProblem)
    }

    /// Writes what's still missing for `record`, saves config and ownership, restarts lsd and
    /// marks it complete. On a retry (`fresh == false`) a config edited since isn't overwritten.
    func complete(_ record: JournalRecord, fresh: Bool, progress: @Sendable (String) -> Void) throws
        -> (verifications: [Verification], exact: Bool)
    {
        var attempted = false
        var exact = true
        var failure: Error?
        do {
            let current = try store.readFromDisk()
            // Only what isn't written yet. A key someone else changed since is left alone.
            let remaining: [Change] = record.changes.compactMap { c in
                let now = Planner.matches(c.key, in: current)
                if now == c.after { return nil }
                if Planner.equivalent(now, c.before) { return Change(key: c.key, before: now, after: c.after) }
                return nil
            }
            if !remaining.isEmpty {
                progress("Writing settings…")
                attempted = true
                // Saved before writing: if the write lands and FileRouter stops right after, the
                // restart is still owed.
                try journal.update(record.id) { $0.needsRestart = true }
                exact = try Committer(store: store).commit(remaining).isExact
            }
            try journal.update(record.id) { $0.state = .written }
            let now = try configs.readRaw()
            if let after = record.configAfter, now != after, fresh || now == record.configBefore {
                try configs.write(after)
            }
            if let after = record.configAfter {
                try writeAppliedConfig(after)
            } else if record.isUninstall {
                // Nothing is applied after an uninstall. Other records without a config (a snapshot
                // restore) leave the last applied one alone (review 2, L13).
                try writeAppliedConfig(nil)
            }
            var map = try owners.load()
            for slot in record.ownershipAfter ?? [] { map[slot.key] = slot.value }
            try owners.save(map)
        } catch {
            failure = error
        }
        // After any write, always try the restart, even if a later step failed.
        let restart = attempted || ((try? journal.load().first { $0.id == record.id }?.needsRestart) ?? nil) == true
        if restart {
            do {
                progress("Restarting LaunchServices…")
                try hooks.restartLSD()
                try journal.update(record.id) { $0.needsRestart = false }
            } catch {
                if failure == nil { failure = EngineError.restartFailed(String(describing: error)) }
            }
        }
        if let failure { throw failure }
        try journal.update(record.id) { $0.state = .complete }
        progress("Checking the result…")
        // Types that go back to how they were are only notes; apps the user chose must open.
        let released = Set((record.ownershipAfter ?? []).filter { $0.value == nil }.map(\.key))
        let restoring = record.isUninstall ? Set(record.changes.map(\.key)) : released
        let checks = restart ? verify(record.changes, extensions: extensionMap(record), restoring: restoring) : []
        return (checks, exact)
    }

    func extensionMap(_ record: JournalRecord) -> [HandlerKey: [String]] {
        var map: [HandlerKey: [String]] = [:]
        for slot in (record.ownershipBefore ?? []) + (record.ownershipAfter ?? []) {
            if let e = slot.value?.extensions, !e.isEmpty { map[slot.key] = e }
        }
        return map
    }

    /// Last guard: every entry FileRouter creates must be for a type it may set.
    /// Releases (keys FileRouter stops managing) put back earlier entries and aren't checked.
    static func guardWrites(_ changes: [Change], desired: DesiredState) throws {
        for change in changes where desired.handlers[change.key] != nil {
            for entry in change.after {
                if let why = TypeGuard.reason(forKey: change.key, writing: entry.roleAll ?? "") {
                    throw EngineError.forbidden(TypeResolver.label(for: change.key), reason: why)
                }
            }
        }
    }

    // MARK: FileRouter Helper

    /// Registers the helper inside this app if LaunchServices doesn't already point at it.
    /// lsd saves registrations about 10 s later, so wait before restarting it, then check again.
    func ensureHelperRegistered(_ progress: @Sendable (String) -> Void) throws -> Bool {
        guard let helper = helperAppURL, FileManager.default.fileExists(atPath: helper.path) else {
            throw EngineError.helperMissing
        }
        if helperStatus().isCurrent { return false }
        // macOS would remember a path that disappears later (a disk image, a quarantined download).
        guard Self.isLastingLocation(helper) else { throw EngineError.helperNotRegistered }
        progress("Registering FileRouter Helper (about 12 seconds)…")
        guard hooks.registerHelper(helper) else { throw EngineError.helperNotRegistered }
        hooks.wait(helperRegistrationWait)
        guard helperStatus().isCurrent else { throw EngineError.helperNotRegistered }
        return true
    }

    public enum HelperRepair: Sendable, Equatable {
        /// Nothing to do: no type uses the helper, or macOS already uses the one in this copy.
        case notNeeded
        /// Registered the helper inside this copy. `previous` is where macOS had it before.
        case reregistered(previous: URL?, types: [HandlerKey])
        /// macOS uses the helper in another copy of FileRouter that is still there. Taking it over
        /// needs the user's OK (owner decision D5, review 2, H6). `app` is that copy.
        case otherCopy(app: URL, types: [HandlerKey])
        /// The helper is in use but this copy can't take over (temporary location, or macOS refused).
        case failed(String, types: [HandlerKey])
    }

    /// The FileRouter.app around a helper (…/FileRouter.app/Contents/Helpers/FileRouter Helper.app).
    public static func appBundle(containing helper: URL) -> URL {
        helper.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// If FileRouter was moved, macOS still knows the helper at the old place, which may be gone.
    /// Registering the helper inside this copy makes every type that uses it work again (files
    /// without an extension, .ts). No settings are written, so no lock, snapshot or lsd restart
    /// is needed. Another copy that is still there is only replaced with `takeOver` (D5).
    public func repairHelperIfMoved(takeOver: Bool = false) -> HelperRepair {
        let status = helperStatus()
        guard !status.isCurrent, let helper = helperAppURL, !isTestFolderWithLiveHooks else { return .notNeeded }
        let types = Identity.keysUsingHelper((try? store.readFromDisk()) ?? [])
        guard !types.isEmpty else { return .notNeeded }
        if !takeOver, let registered = status.registered, FileManager.default.fileExists(atPath: registered.path),
            Self.isLastingLocation(registered)
        {
            return .otherCopy(app: Self.appBundle(containing: registered), types: types)
        }
        guard Self.isLastingLocation(helper) else {
            return .failed(
                "FileRouter is running from a temporary location. Move it to your Applications folder and open it from there.",
                types: types)
        }
        guard hooks.registerHelper(helper) else { return .failed("macOS didn't accept FileRouter Helper.", types: types) }
        hooks.wait(helperRegistrationWait)
        // "Accepted" isn't enough: macOS must now find the helper in this copy.
        guard helperStatus().isCurrent else {
            return .failed("macOS accepted FileRouter Helper but still uses another copy.", types: types)
        }
        return .reregistered(previous: status.registered, types: types)
    }

    /// A place the app can stay: not a translocated copy, not a read-only disk image, not a
    /// temporary folder, not the Trash (review 2, H6).
    public static func isLastingLocation(_ url: URL) -> Bool {
        func normalized(_ path: String) -> String {
            // Foundation drops "/private" when it resolves links, so compare without it on both sides.
            path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
        }
        let path = normalized(url.resolvingSymlinksInPath().standardizedFileURL.path)
        let temporary = ["/tmp/", "/var/tmp/", "/var/folders/", normalized(NSTemporaryDirectory())]
        if temporary.contains(where: { !$0.isEmpty && path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }) {
            return false
        }
        if path.contains("/AppTranslocation/") || path.contains("/.Trash/") || path.contains("/.Trashes/") {
            return false
        }
        if path.hasPrefix("/Volumes/"),
            (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
        {
            return false
        }
        return true
    }

    // MARK: Checking

    /// Polls until every extension of every changed key opens as expected. Apps the user chose get
    /// up to `verifyTimeout`; types going back to an earlier state (`restoring`) only
    /// `restoreCheckTimeout`, because they're notes, not failures.
    func verify(_ changes: [Change], extensions: [HandlerKey: [String]], restoring: Set<HandlerKey>) -> [Verification] {
        struct Item { let check: Verification; let probe: URL }
        let items: [Item] = changes.flatMap { change -> [Item] in
            let expected = change.after.first?.roleAll
            let previous = expected == nil ? change.before.first?.roleAll : nil
            if expected == nil && previous == nil { return [] }
            let exts = extensions[change.key] ?? TypeResolver.probeExtension(for: change.key).map { [$0] } ?? []
            return exts.compactMap { ext in
                (try? Probes.url(for: ext)).map {
                    Item(
                        check: Verification(
                            key: change.key, ext: ext, expected: expected, previous: previous, actual: nil,
                            restoring: restoring.contains(change.key)),
                        probe: $0)
                }
            }
        }
        func with(_ item: Item, _ actual: String?) -> Verification {
            let c = item.check
            return Verification(
                key: c.key, ext: c.ext, expected: c.expected, previous: c.previous, actual: actual, restoring: c.restoring)
        }
        var actual: [String: String?] = [:]
        var remaining = items
        let start = Date()
        while !remaining.isEmpty {
            let results = resolver(remaining.map(\.probe))
            for (i, item) in remaining.enumerated() { actual[item.probe.path] = i < results.count ? results[i] : nil }
            remaining = remaining.filter { !with($0, actual[$0.probe.path] ?? nil).matches }
            let elapsed = Date().timeIntervalSince(start)
            if remaining.isEmpty || elapsed >= verifyTimeout { break }
            if elapsed >= restoreCheckTimeout && remaining.allSatisfy(\.check.restoring) { break }
            hooks.wait(0.5)
        }
        return items.map { with($0, actual[$0.probe.path] ?? nil) }
    }

    // MARK: Unfinished work

    /// An apply or undo that stopped midway (crash, quit, failed restart), if any.
    public func pendingRecord() throws -> JournalRecord? {
        try journal.load().last { $0.needsRecovery }
    }

    public enum Finished: Sendable {
        case applied(ApplyReport)
        case undone(UndoReport)
    }

    /// Finishes the unfinished record: completes the apply, or completes the undo that started
    /// (with every change undone together with it).
    public func finishPending(progress: @Sendable (String) -> Void = { _ in }) throws -> Finished? {
        try checkSafe()
        let lock = try WriteLock(paths: paths)
        defer { withExtendedLifetime(lock) {} }
        guard let record = try pendingRecord() else { return nil }
        if record.undoStartedAt != nil {
            let group = try journal.load().filter { $0.undoStartedAt != nil && !$0.isUndone }.reversed()
            return .undone(try undoLocked(Array(group), progress: progress))
        }
        let result = try complete(record, fresh: false, progress: progress)
        return .applied(ApplyReport(
            snapshotID: record.snapshotID, changes: record.changes, skippedReleases: [],
            verifications: result.verifications, commitExact: result.exact))
    }

    // MARK: Ask macOS

    public struct AskResult: Sendable, Identifiable {
        public let key: HandlerKey
        public let bundleID: String
        /// What opens it afterwards (lowercased), or nil.
        public let now: String?
        public let error: String?
        public var ok: Bool { error == nil && now == bundleID.lowercased() }
        public var id: HandlerKey { key }
    }

    /// Only declared types can be set through macOS's own API (not public.data, not dyn.* types).
    public static func canAskMacOS(_ key: HandlerKey) -> Bool {
        guard key != Desired.noExtensionKey, case .contentType(let id) = key, let type = UTType(id) else { return false }
        return !type.isDynamic
    }

    /// Sets types through macOS's own API, which asks the user once per type. Same safety steps as
    /// an apply: lock, snapshot, an undo record of whatever changed.
    public func askMacOS(
        _ wanted: [HandlerKey: String], progress: @Sendable (String) -> Void = { _ in }
    ) async throws -> [AskResult] {
        try checkSafe()
        let lock = try WriteLock(paths: paths)
        defer { withExtendedLifetime(lock) {} }
        if let pending = try pendingRecord() { throw EngineError.unfinished(pending.date) }
        let keys = wanted.keys.filter(Self.canAskMacOS).sorted()
        guard !keys.isEmpty else { return [] }
        let before = try store.readFromDisk()
        let snap = try snapshots.save(before, note: "before Ask macOS")
        var errors: [HandlerKey: String] = [:]
        for (i, key) in keys.enumerated() {
            guard case .contentType(let uti) = key else { continue }
            progress("Asking macOS (\(i + 1) of \(keys.count))…")
            do { try await hooks.setDefault(wanted[key]!, uti) } catch { errors[key] = error.localizedDescription }
        }
        // The API can return before macOS has saved the answer.
        hooks.wait(1)
        let after = try store.readFromDisk()
        let changes = keys.compactMap { key -> Change? in
            let a = Planner.matches(key, in: before), b = Planner.matches(key, in: after)
            return a == b ? nil : Change(key: key, before: a, after: b)
        }
        if !changes.isEmpty {
            var map = try owners.load()
            let slotsBefore = changes.map { OwnershipSlot(key: $0.key, value: map[$0.key]) }
            for c in changes {
                var own = map[c.key] ?? Ownership(original: c.before, written: c.after, extensions: [])
                own.written = c.after
                map[c.key] = own
            }
            let slotsAfter = changes.map { OwnershipSlot(key: $0.key, value: map[$0.key]) }
            try journal.append(JournalRecord(
                snapshotID: snap.id, note: "ask macOS", changes: changes, managedAfter: map.keys.sorted(),
                ownershipBefore: slotsBefore, ownershipAfter: slotsAfter, state: .complete))
            try owners.save(map)
        }
        let probes = keys.map { key -> (HandlerKey, URL?) in
            (key, TypeResolver.probeExtension(for: key).flatMap { try? Probes.url(for: $0) })
        }
        let resolved = resolver(probes.compactMap(\.1))
        var byKey: [HandlerKey: String] = [:]
        var i = 0
        for (key, url) in probes where url != nil {
            if i < resolved.count, let app = resolved[i] { byKey[key] = app }
            i += 1
        }
        return keys.map { AskResult(key: $0, bundleID: wanted[$0]!, now: byKey[$0], error: errors[$0]) }
    }

    // MARK: Restore

    /// Emergency: writes a whole snapshot back. `shown` is what the user reviewed; if the current
    /// settings differ from it, nothing is written. Adds an undo record for the typed entries.
    public func restoreSnapshot(_ id: String, shown: [HandlerEntry]) throws -> CommitResult {
        try checkSafe()
        let lock = try WriteLock(paths: paths)
        defer { withExtendedLifetime(lock) {} }
        let target = try snapshots.load(id)
        let current = try store.readFromDisk()
        guard current == shown else { throw EngineError.changedSinceReview }
        let snap = try snapshots.save(current, note: "before restore of \(id)")
        let keys = Set(current.compactMap(\.key)).union(target.entries.compactMap(\.key))
        let changes = keys.sorted().compactMap { key -> Change? in
            let a = Planner.matches(key, in: current), b = Planner.matches(key, in: target.entries)
            return a == b ? nil : Change(key: key, before: a, after: b)
        }
        // A restore doesn't change what FileRouter owns. Recording that lets an undo put the same
        // list back instead of rebuilding it from the shortened history (review 2, L14).
        let owned = try owners.load().sorted { $0.key < $1.key }.map { OwnershipSlot(key: $0.key, value: $0.value) }
        let record = JournalRecord(
            snapshotID: snap.id, note: "restore \(id)", changes: changes, ownershipBefore: owned,
            ownershipAfter: owned, state: .written)
        try journal.append(record)
        try journal.update(record.id) { $0.needsRestart = true }
        try store.write(target.entries)
        let back = try store.readFromDisk()
        let diff = EntryDiff.compare(target.entries, back)
        try hooks.restartLSD()
        try journal.update(record.id) {
            $0.needsRestart = false
            $0.state = .complete
        }
        return CommitResult(missing: diff.onlyInA, unexpected: diff.onlyInB)
    }
}
