import FileRouterCore
import Foundation

public struct Snapshot: Sendable {
    public let id: String
    public let createdAt: Date
    public let note: String
    public let entries: [HandlerEntry]
}

public enum SnapshotError: Error, CustomStringConvertible {
    case readBackMismatch(id: String)
    case malformed(id: String)
    case notFound(id: String)

    public var description: String {
        switch self {
        case .readBackMismatch(let id): "snapshot \(id) did not read back identical; not safe to continue"
        case .malformed(let id): "snapshot \(id) is malformed"
        case .notFound(let id): "snapshot \(id) not found"
        }
    }
}

/// Snapshots of the exact LSHandlers array. A snapshot counts only after it reads back identical.
public struct SnapshotStore: Sendable {
    public static let initialID = "initial"
    public static let keep = 20

    public let paths: Paths

    public init(paths: Paths = Paths()) { self.paths = paths }

    @discardableResult
    public func save(_ entries: [HandlerEntry], note: String, createInitial: Bool = true) throws -> Snapshot {
        let fm = FileManager.default
        try fm.createDirectory(at: paths.snapshotsDirectory, withIntermediateDirectories: true)

        // The first snapshot ever is also kept as "initial" and never overwritten.
        // A new "initial" that fails its read-back check is removed, so it can't be trusted later.
        if createInitial, !fm.fileExists(atPath: url(for: Self.initialID).path) {
            do {
                try write(entries, id: Self.initialID, note: "first state seen by FileRouter")
            } catch {
                try? fm.removeItem(at: url(for: Self.initialID))
                throw error
            }
        }

        var id = Self.timestamp(Date())
        var n = 1
        while fm.fileExists(atPath: url(for: id).path) {
            n += 1
            id = Self.timestamp(Date()) + "-\(n)"
        }
        let snapshot = try write(entries, id: id, note: note)
        try prune()
        return snapshot
    }

    public func load(_ id: String) throws -> Snapshot {
        let url = url(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else { throw SnapshotError.notFound(id: id) }
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        guard let root = plist as? [String: Any],
            let created = root["createdAt"] as? Date,
            let handlers = root[LSKeys.handlers]
        else { throw SnapshotError.malformed(id: id) }
        return Snapshot(
            id: id, createdAt: created,
            note: root["note"] as? String ?? "",
            entries: try LSHandlersCodec.decode(handlers: handlers))
    }

    /// Newest first; "initial" last.
    public func list() throws -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: paths.snapshotsDirectory.path)) ?? []
        let ids = names.filter { $0.hasSuffix(".plist") }.map { String($0.dropLast(6)) }
        return ids.filter { $0 != Self.initialID }.sorted(by: >) + ids.filter { $0 == Self.initialID }
    }

    @discardableResult
    private func write(_ entries: [HandlerEntry], id: String, note: String) throws -> Snapshot {
        let created = Date()
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let root: [String: Any] = [
            "createdAt": created,
            "osVersion": os,
            "note": note,
            LSKeys.handlers: entries.map(\.anyValue),
        ]
        // Binary keeps dates and numbers exact, so the read-back check is meaningful.
        // Inspect with: plutil -p <file>
        let data = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        try data.write(to: url(for: id), options: .atomic)

        let back = try load(id)
        guard back.entries == entries else { throw SnapshotError.readBackMismatch(id: id) }
        return back
    }

    private func prune() throws {
        let old = try list().filter { $0 != Self.initialID }.dropFirst(Self.keep)
        for id in old { try FileManager.default.removeItem(at: url(for: id)) }
    }

    private func url(for id: String) -> URL {
        paths.snapshotsDirectory.appending(path: "\(id).plist")
    }

    private static func timestamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        // UTC, so a clock or time-zone change can't make an old snapshot look new (or the reverse).
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH-mm-ss'Z'"
        return f.string(from: date)
    }
}
