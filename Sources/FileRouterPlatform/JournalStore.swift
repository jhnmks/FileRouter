import FileRouterCore
import Foundation

public struct JournalStore: Sendable {
    public let paths: Paths

    public init(paths: Paths = Paths()) { self.paths = paths }

    public func load() throws -> [JournalRecord] {
        guard FileManager.default.fileExists(atPath: paths.journalFile.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([JournalRecord].self, from: Data(contentsOf: paths.journalFile))
    }

    public func save(_ records: [JournalRecord]) throws {
        try FileManager.default.createDirectory(at: paths.stateDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(records).write(to: paths.journalFile, options: .atomic)
    }

    public func append(_ record: JournalRecord) throws {
        try save(try load() + [record])
    }

    public func markUndone(_ id: UUID) throws {
        var records = try load()
        for i in records.indices where records[i].id == id { records[i].undoneAt = Date() }
        try save(records)
    }

    public func lastActive() throws -> JournalRecord? {
        try load().last { $0.undoneAt == nil }
    }
}
