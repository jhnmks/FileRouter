import Foundation

/// One apply. Undo reads `changes` and reverses them with `Undo.plan`.
public struct JournalRecord: Sendable, Codable, Identifiable {
    public let id: UUID
    public let date: Date
    public let snapshotID: String
    public let note: String
    public let changes: [Change]
    /// Keys FileRouter manages after this apply. The newest active record defines the current set.
    public let managedAfter: [HandlerKey]?
    /// Whether config.json existed before this apply, and its bytes, so undo can put it back.
    public let hadConfig: Bool?
    public let configBefore: Data?
    public var undoneAt: Date?

    public init(
        snapshotID: String, note: String, changes: [Change], managedAfter: [HandlerKey]? = nil,
        hadConfig: Bool? = nil, configBefore: Data? = nil, date: Date = Date()
    ) {
        self.id = UUID()
        self.date = date
        self.snapshotID = snapshotID
        self.note = note
        self.changes = changes
        self.managedAfter = managedAfter
        self.hadConfig = hadConfig
        self.configBefore = configBefore
    }
}
