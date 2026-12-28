import FileRouterCore
import Foundation

public enum OwnershipError: Error, CustomStringConvertible {
    case unreadable(String)
    case initialSnapshotMissing

    public var description: String {
        switch self {
        case .unreadable(let why): "FileRouter's record of the types it manages can't be read: \(why)"
        case .initialSnapshotMissing:
            "FileRouter can't tell how some types looked before it changed them (the \"initial\" snapshot is missing or damaged), so it won't release them. Nothing was written."
        }
    }
}

/// `ownership.json`: per managed type, the entries from just before FileRouter took it over and
/// what FileRouter last wrote. Built from the undo history the first time (users of 1.1 and older).
public struct OwnershipStore: Sendable {
    public let paths: Paths

    public init(paths: Paths = Paths()) { self.paths = paths }

    public func load() throws -> [HandlerKey: Ownership] {
        let data: Data
        do {
            data = try Data(contentsOf: paths.ownershipFile)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return try backfill()
        } catch {
            throw OwnershipError.unreadable(error.localizedDescription)
        }
        do {
            let slots = try JSONDecoder().decode([OwnershipSlot].self, from: data)
            return Dictionary(slots.compactMap { s in s.value.map { (s.key, $0) } }, uniquingKeysWith: { _, b in b })
        } catch {
            throw OwnershipError.unreadable(error.localizedDescription)
        }
    }

    public func save(_ map: [HandlerKey: Ownership]) throws {
        try FileManager.default.createDirectory(at: paths.stateDirectory, withIntermediateDirectories: true)
        let slots = map.keys.sorted().map { OwnershipSlot(key: $0, value: map[$0]) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(slots).write(to: paths.ownershipFile, options: .atomic)
    }

    /// Rebuilds ownership from the undo history: the first change FileRouter made to a key gives
    /// its "before"; the last gives what FileRouter wrote.
    func backfill() throws -> [HandlerKey: Ownership] {
        let records = try JournalStore(paths: paths).load().filter { !$0.isUndone }
        guard !records.isEmpty else { return [:] }
        var map: [HandlerKey: Ownership] = [:]
        for record in records {
            if let slots = record.ownershipAfter {
                for s in slots { map[s.key] = s.value }
                continue
            }
            for change in record.changes {
                if change.after.isEmpty {
                    map[change.key] = nil
                } else if var own = map[change.key] {
                    own.written = change.after
                    map[change.key] = own
                } else {
                    map[change.key] = Ownership(original: change.before, written: change.after, extensions: [])
                }
            }
        }
        // The newest record says which keys are managed. Keys it lists but no change mentions
        // (already set before FileRouter wrote anything) take their "before" from `initial`.
        if let managed = records.last(where: { $0.managedAfter != nil })?.managedAfter {
            let wanted = Set(managed)
            for key in map.keys where !wanted.contains(key) { map[key] = nil }
            let missing = wanted.subtracting(map.keys)
            if !missing.isEmpty {
                guard let initial = try? SnapshotStore(paths: paths).load(SnapshotStore.initialID) else {
                    throw OwnershipError.initialSnapshotMissing
                }
                let current = try HandlerStore(paths: paths).readFromDisk()
                for key in missing {
                    map[key] = Ownership(
                        original: Planner.matches(key, in: initial.entries),
                        written: Planner.matches(key, in: current), extensions: [])
                }
            }
        }
        return map
    }
}
