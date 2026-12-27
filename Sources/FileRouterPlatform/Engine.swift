import CoreServices
import FileRouterCore
import Foundation

public struct PlannedApply: Sendable {
    public let changes: [Change]
    public let desired: DesiredState
    public let managedBefore: Set<HandlerKey>
    public let managedAfter: Set<HandlerKey>
    public var needsHelper: Bool { desired.handlers[Desired.noExtensionKey] != nil }
}

public struct Verification: Sendable, Identifiable {
    public let key: HandlerKey
    public let ext: String
    public let expected: String
    public let actual: String?
    public var ok: Bool { actual == expected.lowercased() }
    public var id: String { "\(key)|\(ext)" }
}

public struct ApplyReport: Sendable {
    public let snapshotID: String
    public let changes: [Change]
    public let verifications: [Verification]
    public let commitExact: Bool
    public let registeredHelper: Bool
    public var failures: [Verification] { verifications.filter { !$0.ok } }
}

public struct UndoPreview: Sendable {
    public let record: JournalRecord
    public let plan: UndoPlan
}

public struct UndoReport: Sendable {
    public let reverted: [Change]
    public let conflicts: [Conflict]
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
    case nothingToUndo

    public var description: String {
        switch self {
        case .helperMissing:
            "FileRouter Helper was not found next to this program. Run FileRouter from its app bundle."
        case .nothingToUndo: "There is nothing to undo."
        }
    }
}

/// Plans, applies, checks and undoes. Shared by the CLI and the window.
/// Every write: lock, snapshot (read back), re-read, write, lsd restart once, check.
public struct Engine: Sendable {
    public static let helperRegistrationWait: Double = 12
    public static let verifyTimeout: Double = 15

    public let paths: Paths
    public let helperAppURL: URL?
    public let resolver: AppResolver

    public init(paths: Paths = Paths(), helperAppURL: URL?, resolver: @escaping AppResolver) {
        self.paths = paths
        self.helperAppURL = helperAppURL
        self.resolver = resolver
    }

    private var store: HandlerStore { HandlerStore(paths: paths) }
    private var snapshots: SnapshotStore { SnapshotStore(paths: paths) }
    private var journal: JournalStore { JournalStore(paths: paths) }
    private var configs: ConfigStore { ConfigStore(paths: paths) }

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
        HelperStatus(embedded: helperAppURL, registered: LaunchServicesControl.appURL(bundleID: Identity.helperBundleID))
    }

    public func managedKeys() throws -> Set<HandlerKey> {
        Set(try journal.load().last { $0.undoneAt == nil && $0.managedAfter != nil }?.managedAfter ?? [])
    }

    public func desired(_ config: RouterConfig) -> DesiredState {
        Desired.build(config, helperBundleID: Identity.helperBundleID, keyFor: TypeResolver.key(for:))
    }

    public func plan(_ config: RouterConfig, actual: [String: String], current: [HandlerEntry]? = nil) throws -> PlannedApply {
        let current = try current ?? store.readFromDisk()
        let desired = desired(config)
        let managed = try managedKeys()
        let initial = (try? snapshots.load(SnapshotStore.initialID).entries) ?? current
        let changes = Desired.changes(
            current: current, desired: desired, managedBefore: managed, initial: initial,
            isAlreadyEffective: { key, app in
                // Every extension must already open with the app. Apps often declare only some
                // extensions of a type (Zed: .cpp but not .cxx), and those still need an entry.
                guard let exts = desired.extensions[key], !exts.isEmpty else { return false }
                return exts.allSatisfy { actual[$0] == app.lowercased() }
            })
        return PlannedApply(
            changes: changes, desired: desired, managedBefore: managed, managedAfter: Set(desired.handlers.keys))
    }

    // MARK: Applying

    public func apply(
        _ config: RouterConfig, actual: [String: String], progress: @Sendable (String) -> Void = { _ in }
    ) throws -> ApplyReport {
        let lock = try WriteLock(paths: paths)
        defer { withExtendedLifetime(lock) {} }

        progress("Saving a snapshot…")
        let current = try store.readFromDisk()
        let snapshot = try snapshots.save(current, note: "before apply")
        let planned = try plan(config, actual: actual, current: current)

        var registered = false
        if planned.needsHelper, !planned.changes.isEmpty {
            registered = try ensureHelperRegistered(progress)
        }

        var exact = true
        if !planned.changes.isEmpty {
            progress("Writing settings…")
            exact = try Committer(store: store).commit(planned.changes).isExact
        }
        let before = configs.rawData()
        if !planned.changes.isEmpty || planned.managedBefore != planned.managedAfter {
            try journal.append(JournalRecord(
                snapshotID: snapshot.id, note: "apply", changes: planned.changes,
                managedAfter: planned.managedAfter.sorted(), hadConfig: before != nil, configBefore: before))
        }
        try configs.save(config)

        var verifications: [Verification] = []
        if !planned.changes.isEmpty {
            progress("Restarting LaunchServices…")
            try LaunchServicesControl.restartLSD()
            progress("Checking the result…")
            verifications = verify(planned)
        }
        return ApplyReport(
            snapshotID: snapshot.id, changes: planned.changes, verifications: verifications,
            commitExact: exact, registeredHelper: registered)
    }

    /// Registers the helper inside this app if LaunchServices doesn't already point at it.
    /// lsd saves registrations about 10 s later, so wait before restarting it.
    private func ensureHelperRegistered(_ progress: @Sendable (String) -> Void) throws -> Bool {
        guard let helper = helperAppURL, FileManager.default.fileExists(atPath: helper.path) else {
            throw EngineError.helperMissing
        }
        if helperStatus().isCurrent { return false }
        progress("Registering FileRouter Helper (about 12 seconds)…")
        LSRegisterURL(helper as CFURL, true)
        Thread.sleep(forTimeInterval: Self.helperRegistrationWait)
        return true
    }

    /// Polls until every extension of every set key opens with its app, up to 15 s.
    private func verify(_ planned: PlannedApply) -> [Verification] {
        struct Item { let key: HandlerKey; let ext: String; let expected: String; let probe: URL }
        let items: [Item] = planned.changes.flatMap { change -> [Item] in
            guard let expected = change.after.first?.roleAll else { return [] }
            let exts = planned.desired.extensions[change.key]
                ?? TypeResolver.probeExtension(for: change.key).map { [$0] } ?? []
            return exts.compactMap { ext in
                (try? Probes.url(for: ext)).map { Item(key: change.key, ext: ext, expected: expected, probe: $0) }
            }
        }
        var actual: [String: String?] = [:]
        var remaining = items
        let start = Date()
        while !remaining.isEmpty {
            let results = resolver(remaining.map(\.probe))
            for (i, item) in remaining.enumerated() { actual[item.probe.path] = i < results.count ? results[i] : nil }
            remaining = remaining.filter { (actual[$0.probe.path] ?? nil) != $0.expected.lowercased() }
            if remaining.isEmpty || Date().timeIntervalSince(start) >= Self.verifyTimeout { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return items.map {
            Verification(key: $0.key, ext: $0.ext, expected: $0.expected, actual: actual[$0.probe.path] ?? nil)
        }
    }

    // MARK: Undo

    public func undoPreview() throws -> UndoPreview? {
        guard let record = try journal.lastActive() else { return nil }
        return UndoPreview(record: record, plan: Undo.plan(reverting: record.changes, current: try store.readFromDisk()))
    }

    /// Reverses the last apply. Keys something else changed since are left alone and reported.
    public func undo(progress: @Sendable (String) -> Void = { _ in }) throws -> UndoReport {
        let lock = try WriteLock(paths: paths)
        defer { withExtendedLifetime(lock) {} }
        guard let record = try journal.lastActive() else { throw EngineError.nothingToUndo }

        progress("Saving a snapshot…")
        let current = try store.readFromDisk()
        try snapshots.save(current, note: "before undo")
        let plan = Undo.plan(reverting: record.changes, current: current)
        if !plan.changes.isEmpty {
            progress("Writing settings…")
            _ = try Committer(store: store).commit(plan.changes)
        }
        try journal.markUndone(record.id)
        if let had = record.hadConfig { try configs.restore(had ? record.configBefore : nil) }
        if !plan.changes.isEmpty {
            progress("Restarting LaunchServices…")
            try LaunchServicesControl.restartLSD()
        }
        return UndoReport(reverted: plan.changes, conflicts: plan.conflicts)
    }
}
