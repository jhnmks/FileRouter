import FileRouterCore
import Foundation
import UniformTypeIdentifiers

public struct PlannedApply: Sendable {
    public let changes: [Change]
    public let desired: DesiredState
    /// Types FileRouter wanted to release but another app changed since; left alone.
    public let skippedReleases: [HandlerKey]
    /// Types left untouched because their chosen app isn't installed.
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

    public var needsHelper: Bool {
        changes.contains { desired.handlers[$0.key]?.caseInsensitiveCompare(Identity.helperBundleID) == .orderedSame }
    }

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

public struct Verification: Sendable, Identifiable {
    public let key: HandlerKey
    public let ext: String
    /// The app that should open it, or nil for a release (it just must not be FileRouter's app any more).
    public let expected: String?
    /// For releases: the app FileRouter had set.
    public let previous: String?
    public let actual: String?

    public var ok: Bool {
        if let expected { return actual == expected.lowercased() }
        guard let previous else { return true }
        return actual != previous.lowercased()
    }

    public var id: String { "\(key)|\(ext)" }
}

public struct ApplyReport: Sendable {
    public let snapshotID: String?
    public let changes: [Change]
    public let skippedReleases: [HandlerKey]
    public let verifications: [Verification]
    /// The settings file read back exactly as written.
    public let commitExact: Bool
    public var failures: [Verification] { verifications.filter { !$0.ok } }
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
    public let reverted: [Change]
    public let conflicts: [Conflict]
    /// Where edits made to the config after the apply were saved before it was put back.
    public let configBackup: URL?
    public let verifications: [Verification]
    public let commitExact: Bool
    public var failures: [Verification] { verifications.filter { !$0.ok } }
}

public struct HelperStatus: Sendable {
    public let embedded: URL?
    public let registered: URL?

    public var isCurrent: Bool {
        guard let embedded, let registered else { return false }
        return embedded.resolvingSymlinksInPath().standardizedFileURL.path
            == registered.resolvingSymlinksInPath().standardizedFileURL.path
    }
}

public enum EngineError: Error, CustomStringConvertible {
    case helperMissing
    case helperNotRegistered
    case nothingToUndo
    case unsafeTestSetup
    case changedSinceReview
    case forbidden(String, reason: String)
    case restartFailed(String)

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
    public static let helperRegistrationWait: Double = 12
    public static let verifyTimeout: Double = 15

    public let paths: Paths
    public let helperAppURL: URL?
    public let resolver: AppResolver
    public let hooks: SystemHooks

    public init(
        paths: Paths = Paths(), helperAppURL: URL?, resolver: @escaping AppResolver, hooks: SystemHooks = .live
    ) {
        self.paths = paths
        self.helperAppURL = helperAppURL
        self.resolver = resolver
        self.hooks = hooks
    }

    private var store: HandlerStore { HandlerStore(paths: paths) }
    private var snapshots: SnapshotStore { SnapshotStore(paths: paths) }
    private var journal: JournalStore { JournalStore(paths: paths) }
    private var configs: ConfigStore { ConfigStore(paths: paths) }
    private var owners: OwnershipStore { OwnershipStore(paths: paths) }

    /// A test folder with live hooks would restart the real lsd and register real apps.
    private func checkSafe() throws {
        if !paths.isSystem && hooks.isLive { throw EngineError.unsafeTestSetup }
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

    public func desired(_ config: RouterConfig) -> DesiredState {
        Desired.build(config, helperBundleID: Identity.helperBundleID, keyFor: TypeResolver.key(for:))
    }

    /// The config as it was last applied, or nil if FileRouter hasn't recorded one yet.
    private func appliedConfig() throws -> Data? {
        do {
            return try Data(contentsOf: paths.appliedConfigFile)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    private func writeAppliedConfig(_ data: Data?) throws {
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
        return Inputs(
            current: try store.readFromDisk(), ownership: try owners.load(), configFile: try self.configs.readRaw(),
            appliedConfig: try appliedConfig(), installed: installed)
    }

    /// Types whose chosen app isn't installed are left exactly as they are.
    private func missingApps(_ desired: DesiredState, _ installed: [String: Bool]) -> [HandlerKey: String] {
        var out: [HandlerKey: String] = [:]
        for (key, app) in desired.handlers where key != Desired.noExtensionKey {
            // Apps not in the map were just picked in the window, so they exist.
            if installed[app.lowercased()] == false { out[key] = app }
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

    /// Pure: no disk access.
    public func plan(_ config: RouterConfig, inputs: Inputs) throws -> PlannedApply {
        let current = inputs.current
        let desired = desired(config)
        let ownership = inputs.ownership
        let frozen = missingApps(desired, inputs.installed)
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

        var planned = try plan(config)
        if let approved, !planned.matches(approved) { throw EngineError.changedSinceReview }
        try Self.guardWrites(planned.changes, desired: planned.desired)
        guard !planned.isEmpty else {
            return ApplyReport(snapshotID: nil, changes: [], skippedReleases: [], verifications: [], commitExact: true)
        }

        if planned.needsHelper, try ensureHelperRegistered(progress) {
            // Something may have changed during the wait.
            let again = try plan(config)
            guard again.matches(planned) else { throw EngineError.changedSinceReview }
            planned = again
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
            verifications: result.verifications, commitExact: result.exact)
    }

    /// Writes what's still missing for `record`, saves config and ownership, restarts lsd and
    /// marks it complete. On a retry (`fresh == false`) a config edited since isn't overwritten.
    private func complete(_ record: JournalRecord, fresh: Bool, progress: @Sendable (String) -> Void) throws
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
                exact = try Committer(store: store).commit(remaining).isExact
            }
            try journal.update(record.id) {
                $0.state = .written
                if attempted { $0.needsRestart = true }
            }
            let now = try configs.readRaw()
            if let after = record.configAfter, now != after, fresh || now == record.configBefore {
                try configs.write(after)
            }
            try writeAppliedConfig(record.configAfter)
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
        let checks = restart ? verify(record.changes, extensions: extensionMap(record)) : []
        return (checks, exact)
    }

    private func extensionMap(_ record: JournalRecord) -> [HandlerKey: [String]] {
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

    /// Registers the helper inside this app if LaunchServices doesn't already point at it.
    /// lsd saves registrations about 10 s later, so wait before restarting it, then check again.
    private func ensureHelperRegistered(_ progress: @Sendable (String) -> Void) throws -> Bool {
        guard let helper = helperAppURL, FileManager.default.fileExists(atPath: helper.path) else {
            throw EngineError.helperMissing
        }
        if helperStatus().isCurrent { return false }
        // macOS would remember a path that disappears later (a disk image, a quarantined download).
        guard Self.isLastingLocation(helper) else { throw EngineError.helperNotRegistered }
        progress("Registering FileRouter Helper (about 12 seconds)…")
        guard hooks.registerHelper(helper) else { throw EngineError.helperNotRegistered }
        hooks.wait(Self.helperRegistrationWait)
        guard helperStatus().isCurrent else { throw EngineError.helperNotRegistered }
        return true
    }

    public enum HelperRepair: Sendable, Equatable {
        /// Nothing to do: files without an extension don't use the helper, or it's registered here.
        case notNeeded
        /// Registered the helper inside this copy. `previous` is where macOS had it before.
        case reregistered(previous: URL?)
        /// The helper is in use but this copy can't take over (temporary location, or macOS refused).
        case failed(String)
    }

    /// If FileRouter was moved, macOS still knows the helper at the old place, which may be gone.
    /// Registering the helper inside this copy fixes "files without an extension" again. No
    /// settings are written, so no lock, snapshot or lsd restart is needed.
    public func repairHelperIfMoved() -> HelperRepair {
        let status = helperStatus()
        guard !status.isCurrent, let helper = helperAppURL else { return .notNeeded }
        let inUse = ((try? store.readFromDisk()) ?? []).contains {
            $0.key == Desired.noExtensionKey && $0.roleAll?.lowercased() == Identity.helperBundleID
        }
        guard inUse else { return .notNeeded }
        guard !(!paths.isSystem && hooks.isLive) else { return .notNeeded }
        guard Self.isLastingLocation(helper) else {
            return .failed("FileRouter is running from a temporary location. Move it to your Applications folder and open it from there.")
        }
        guard hooks.registerHelper(helper) else { return .failed("macOS didn't accept FileRouter Helper.") }
        return .reregistered(previous: status.registered)
    }

    /// A place the app can stay: not a translocated copy, not a read-only disk image, not a temporary folder.
    public static func isLastingLocation(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        if path.contains("/AppTranslocation/") || path.hasPrefix("/private/var/folders/") { return false }
        if path.hasPrefix("/Volumes/"),
            (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
        {
            return false
        }
        return true
    }

    /// Polls until every extension of every changed key opens as expected, up to 15 s.
    /// Set keys must open with their app; released keys must no longer open with FileRouter's app.
    private func verify(_ changes: [Change], extensions: [HandlerKey: [String]]) -> [Verification] {
        struct Item { let key: HandlerKey; let ext: String; let expected: String?; let previous: String?; let probe: URL }
        let items: [Item] = changes.flatMap { change -> [Item] in
            let expected = change.after.first?.roleAll
            let previous = expected == nil ? change.before.first?.roleAll : nil
            if expected == nil && previous == nil { return [] }
            let exts = extensions[change.key] ?? TypeResolver.probeExtension(for: change.key).map { [$0] } ?? []
            return exts.compactMap { ext in
                (try? Probes.url(for: ext)).map {
                    Item(key: change.key, ext: ext, expected: expected, previous: previous, probe: $0)
                }
            }
        }
        func ok(_ item: Item, _ actual: String?) -> Bool {
            Verification(key: item.key, ext: item.ext, expected: item.expected, previous: item.previous, actual: actual).ok
        }
        var actual: [String: String?] = [:]
        var remaining = items
        let start = Date()
        while !remaining.isEmpty {
            let results = resolver(remaining.map(\.probe))
            for (i, item) in remaining.enumerated() { actual[item.probe.path] = i < results.count ? results[i] : nil }
            remaining = remaining.filter { !ok($0, actual[$0.probe.path] ?? nil) }
            if remaining.isEmpty || Date().timeIntervalSince(start) >= Self.verifyTimeout { break }
            hooks.wait(0.5)
        }
        return items.map {
            Verification(
                key: $0.key, ext: $0.ext, expected: $0.expected, previous: $0.previous,
                actual: actual[$0.probe.path] ?? nil)
        }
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

    /// Finishes the unfinished record: completes the apply, or completes the undo that started.
    public func finishPending(progress: @Sendable (String) -> Void = { _ in }) throws -> Finished? {
        try checkSafe()
        let lock = try WriteLock(paths: paths)
        defer { withExtendedLifetime(lock) {} }
        guard let record = try pendingRecord() else { return nil }
        if record.undoStartedAt != nil {
            return .undone(try undoLocked(record, progress: progress))
        }
        let result = try complete(record, fresh: false, progress: progress)
        return .applied(ApplyReport(
            snapshotID: record.snapshotID, changes: record.changes, skippedReleases: [],
            verifications: result.verifications, commitExact: result.exact))
    }

    // MARK: Uninstall

    /// The config with nothing chosen: applying it releases every type FileRouter manages.
    public static func releasingAll(_ config: RouterConfig) -> RouterConfig {
        var c = config
        c.groups = [:]
        c.overrides = [:]
        c.excluded = []
        return c
    }

    public struct UninstallReport: Sendable {
        public let apply: ApplyReport
        /// Where the settings file was kept (nil if deleted or there was none).
        public let keptConfig: URL?
    }

    public enum UninstallError: Error, CustomStringConvertible {
        case notReleased([String])

        public var description: String {
            switch self {
            case .notReleased(let labels):
                "\(labels.joined(separator: ", ")) didn't go back to how they were before FileRouter, so FileRouter wasn't removed. Try again, or use Undo."
            }
        }
    }

    /// Safety rule 9: release every managed type before the helper goes away, then make
    /// LaunchServices forget the helper. Stops (removing nothing) if anything still points at it.
    /// `approved` is the release plan the user reviewed. The app moves itself to the Trash afterwards.
    public func prepareUninstall(
        _ config: RouterConfig, approved: PlannedApply, deleteData: Bool,
        progress: @Sendable (String) -> Void = { _ in }
    ) throws -> UninstallReport {
        let originalConfig = try configs.readRaw()
        let report = try apply(Self.releasingAll(config), approved: approved, progress: progress)
        let failed = report.failures.map { $0.ext.isEmpty ? "Files without an extension" : ".\($0.ext)" }
        guard report.commitExact, failed.isEmpty else { throw UninstallError.notReleased(failed) }
        // Nothing may still send files to the helper once it's gone.
        let stillOurs = try store.readFromDisk().filter { $0.roles.values.contains(Identity.helperBundleID) }
        guard stillOurs.isEmpty else {
            throw UninstallError.notReleased(stillOurs.compactMap(\.key).map(TypeResolver.label(for:)))
        }
        if let helper = helperAppURL { hooks.unregister(helper) }

        if deleteData {
            let fm = FileManager.default
            if fm.fileExists(atPath: paths.stateDirectory.path) { try fm.removeItem(at: paths.stateDirectory) }
            try configs.restore(nil)
            let dir = paths.configFile.deletingLastPathComponent()
            if (try? fm.contentsOfDirectory(atPath: dir.path))?.isEmpty == true { try? fm.removeItem(at: dir) }
            return UninstallReport(apply: report, keptConfig: nil)
        }
        // Keep the user's choices, so reinstalling shows them ready to apply again.
        if let originalConfig { try configs.write(originalConfig) }
        return UninstallReport(apply: report, keptConfig: originalConfig == nil ? nil : paths.configFile)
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
        let record = JournalRecord(
            snapshotID: snap.id, note: "restore \(id)", changes: changes, state: .written)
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

    // MARK: Undo

    public func undoPreview() throws -> UndoPreview? {
        guard let record = try journal.lastActive() else { return nil }
        let before = record.configBefore.flatMap { try? ConfigStore.decode($0) }
        let now = (try? configs.readRaw())?.flatMap { try? ConfigStore.decode($0) }
        return UndoPreview(
            record: record, plan: Undo.plan(reverting: record.changes, current: try store.readFromDisk()),
            configBefore: record.hadConfig == true ? before : (record.hadConfig == false ? RouterConfig() : nil),
            configNow: now)
    }

    /// Every record, newest first: applies, Ask macOS and restores, undone or not.
    public func history() throws -> [JournalRecord] { try journal.load().reversed() }

    /// The records "Undo Back to Here" would reverse: `id` and everything newer that isn't undone,
    /// newest first. Empty if `id` is already undone.
    public func recordsToUndo(backTo id: UUID) throws -> [JournalRecord] {
        let active = try journal.load().filter { !$0.isUndone }
        guard let index = active.firstIndex(where: { $0.id == id }) else { return [] }
        return active[index...].reversed()
    }

    /// Reverses `id` and every newer change, newest first, one at a time under one lock. `shown` is
    /// the list the user confirmed; if it changed, nothing is written. Stops at the first failure
    /// (the changes undone so far stay undone and each failed undo can be retried).
    public func undoBack(
        to id: UUID, shown: [UUID], progress: @Sendable (String) -> Void = { _ in }
    ) throws -> UndoReport {
        try checkSafe()
        let lock = try WriteLock(paths: paths)
        defer { withExtendedLifetime(lock) {} }
        let records = try recordsToUndo(backTo: id)
        guard !records.isEmpty else { throw EngineError.nothingToUndo }
        guard records.map(\.id) == shown else { throw EngineError.changedSinceReview }
        var reverted: [Change] = [], conflicts: [Conflict] = [], checks: [Verification] = []
        var backup: URL?
        var exact = true
        for (i, record) in records.enumerated() {
            progress("Undoing change \(i + 1) of \(records.count)…")
            let r = try undoLocked(record, progress: { _ in })
            reverted += r.reverted
            conflicts += r.conflicts
            checks += r.verifications
            backup = r.configBackup ?? backup
            exact = exact && r.commitExact
        }
        return UndoReport(
            reverted: reverted, conflicts: conflicts, configBackup: backup, verifications: checks, commitExact: exact)
    }

    /// Reverses the newest record. `recordID` is the one the user reviewed; if a newer one exists,
    /// nothing is written. Keys something else changed since are left alone and reported.
    public func undo(recordID: UUID? = nil, progress: @Sendable (String) -> Void = { _ in }) throws -> UndoReport {
        try checkSafe()
        let lock = try WriteLock(paths: paths)
        defer { withExtendedLifetime(lock) {} }
        guard let record = try journal.lastActive() else { throw EngineError.nothingToUndo }
        if let recordID, recordID != record.id { throw EngineError.changedSinceReview }
        return try undoLocked(record, progress: progress)
    }

    /// The record is marked undone only at the very end, so a failed undo can be retried on the
    /// same record.
    private func undoLocked(_ record: JournalRecord, progress: @Sendable (String) -> Void) throws -> UndoReport {
        let current = try store.readFromDisk()
        let plan = Undo.plan(reverting: record.changes, current: current)
        if !plan.changes.isEmpty {
            progress("Saving a snapshot…")
            try snapshots.save(current, note: "before undo")
        }
        try journal.update(record.id) { $0.undoStartedAt = $0.undoStartedAt ?? Date() }

        var attempted = false
        var exact = true
        var backup: URL?
        var failure: Error?
        do {
            if !plan.changes.isEmpty {
                progress("Writing settings…")
                attempted = true
                exact = try Committer(store: store).commit(plan.changes).isExact
            }
            if let had = record.hadConfig {
                let target = had ? record.configBefore : nil
                let now = try configs.readRaw()
                if now != target {
                    // Edits made after the apply are kept in a backup before the file is put back.
                    if let now, now != record.configAfter { backup = try configs.backupCopy(now) }
                    try configs.restore(target)
                }
                try writeAppliedConfig(target)
            }
            if let before = record.ownershipBefore {
                var map = try owners.load()
                let skipped = Set(plan.conflicts.map(\.key))
                for slot in before where !skipped.contains(slot.key) { map[slot.key] = slot.value }
                try owners.save(map)
            }
        } catch {
            failure = error
        }
        if attempted || record.needsRestart == true {
            do {
                progress("Restarting LaunchServices…")
                try hooks.restartLSD()
            } catch {
                if failure == nil { failure = EngineError.restartFailed(String(describing: error)) }
            }
        }
        if let failure { throw failure }

        let checks = attempted ? verify(plan.changes, extensions: extensionMap(record)) : []
        try journal.markUndone(record.id)
        // Records from before 1.2 have no ownership slots: rebuild ownership from the history.
        if record.ownershipBefore == nil, FileManager.default.fileExists(atPath: paths.ownershipFile.path) {
            try FileManager.default.removeItem(at: paths.ownershipFile)
        }
        return UndoReport(
            reverted: plan.changes, conflicts: plan.conflicts, configBackup: backup, verifications: checks,
            commitExact: exact)
    }
}
