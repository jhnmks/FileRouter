import FileRouterCore
import Foundation

public enum JournalError: FileRouterError {
    case unreadable(String)

    public var description: String {
        switch self {
        case .unreadable(let why):
            "FileRouter's undo history can't be read (\(why)). Your file types are unchanged. Move the file journal.json out of ~/Library/Application Support/FileRouter to start a new history."
        }
    }
}

/// The undo history. Records are decoded one at a time, so one damaged record doesn't block
/// everything; damaged records are kept as they are and skipped.
public struct JournalStore: Sendable {
    /// Complete or undone records kept; unfinished ones are always kept.
    public static let keep = 50

    public let paths: Paths

    public init(paths: Paths = Paths()) { self.paths = paths }

    private struct Loaded {
        var records: [JournalRecord]
        /// Raw JSON of records that didn't decode, written back untouched.
        var damaged: [Any]
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        // Fractional seconds, so dates inside entries round-trip exactly.
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true)))
        }
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let s = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date(s, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) {
                return date
            }
            if let date = try? Date(s, strategy: .iso8601) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad date \(s)"))
        }
        return d
    }()

    private func loadAll() throws -> Loaded {
        let data: Data
        do {
            data = try Data(contentsOf: paths.journalFile)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Loaded(records: [], damaged: [])
        } catch {
            throw JournalError.unreadable(error.localizedDescription)
        }
        guard let items = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            throw JournalError.unreadable("it isn't a list of records")
        }
        var out = Loaded(records: [], damaged: [])
        for item in items {
            if let raw = try? JSONSerialization.data(withJSONObject: item),
                let record = try? Self.decoder.decode(JournalRecord.self, from: raw)
            {
                out.records.append(record)
            } else {
                out.damaged.append(item)
            }
        }
        return out
    }

    private func saveAll(_ loaded: Loaded) throws {
        try FileManager.default.createDirectory(at: paths.stateDirectory, withIntermediateDirectories: true)
        // Keep every unfinished record, and the newest finished ones.
        var records = loaded.records
        let finished = records.indices.filter { !records[$0].needsRecovery }
        if finished.count > Self.keep {
            let drop = Set(finished.prefix(finished.count - Self.keep))
            records = records.indices.filter { !drop.contains($0) }.map { records[$0] }
        }
        var items: [Any] = loaded.damaged
        for r in records {
            items.append(try JSONSerialization.jsonObject(with: Self.encoder.encode(r)))
        }
        let data = try JSONSerialization.data(withJSONObject: items, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: paths.journalFile, options: .atomic)
    }

    public func load() throws -> [JournalRecord] { try loadAll().records }

    /// How many records couldn't be read and are being skipped.
    public func damagedCount() throws -> Int { try loadAll().damaged.count }

    public func append(_ record: JournalRecord) throws {
        var all = try loadAll()
        all.records.append(record)
        try saveAll(all)
    }

    public func update(_ id: UUID, _ change: (inout JournalRecord) -> Void) throws {
        var all = try loadAll()
        for i in all.records.indices where all.records[i].id == id { change(&all.records[i]) }
        try saveAll(all)
    }

    /// One read and one write for several records (an undo of several changes).
    public func updateAll(_ ids: Set<UUID>, _ change: (inout JournalRecord) -> Void) throws {
        var all = try loadAll()
        for i in all.records.indices where ids.contains(all.records[i].id) { change(&all.records[i]) }
        try saveAll(all)
    }

    public func markUndone(_ id: UUID) throws {
        try update(id) { $0.undoneAt = Date() }
    }

    /// The newest record that hasn't been undone, finished or not.
    public func lastActive() throws -> JournalRecord? {
        try load().last { !$0.isUndone }
    }
}
