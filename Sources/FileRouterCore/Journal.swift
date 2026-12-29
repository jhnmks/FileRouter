import Foundation

/// Where an apply got to. A record is saved as `pending` *before* anything is written, so an apply
/// that fails or is interrupted can always be finished or undone.
public enum RecordState: String, Sendable, Codable {
    /// Saved; settings may or may not have been written yet.
    case pending
    /// Settings written; config, ownership or the lsd restart may still be missing.
    case written
    /// Everything done.
    case complete
}

/// For one type FileRouter manages: what it looked like just before FileRouter took it over,
/// and what FileRouter last wrote. Releasing puts `original` back, but only while the current
/// entries still equal `written` (so another app's change is never overwritten).
public struct Ownership: Sendable, Codable, Hashable {
    public var original: [HandlerEntry]
    public var written: [HandlerEntry]
    /// The extensions that led to this type, for labels and checks after it's released.
    public var extensions: [String]

    public init(original: [HandlerEntry], written: [HandlerEntry], extensions: [String]) {
        self.original = original
        self.written = written
        self.extensions = extensions
    }
}

/// One key's ownership before or after a record (nil = not managed).
public struct OwnershipSlot: Sendable, Codable, Hashable {
    public let key: HandlerKey
    public let value: Ownership?

    public init(key: HandlerKey, value: Ownership?) {
        self.key = key
        self.value = value
    }
}

/// One apply, undo-able. Undo reverses `changes` with `Undo.plan` and puts the config and ownership back.
public struct JournalRecord: Sendable, Codable, Identifiable {
    public let id: UUID
    public let date: Date
    public let snapshotID: String
    public let note: String
    public let changes: [Change]
    /// Keys FileRouter manages after this record (kept for records written before ownership existed).
    public let managedAfter: [HandlerKey]?
    /// Whether config.json existed before, and the config bytes before and after this apply.
    public let hadConfig: Bool?
    public let configBefore: Data?
    public let configAfter: Data?
    /// Ownership of every key this record touched, before and after.
    public let ownershipBefore: [OwnershipSlot]?
    public let ownershipAfter: [OwnershipSlot]?
    /// nil in records from before 1.2: treated as complete.
    public var state: RecordState?
    /// Set after settings are written; cleared after lsd has been restarted.
    public var needsRestart: Bool?
    /// Set when an undo starts; the record counts as undone only once `undoneAt` is set.
    public var undoStartedAt: Date?
    public var undoneAt: Date?

    public init(
        snapshotID: String, note: String, changes: [Change], managedAfter: [HandlerKey]? = nil,
        hadConfig: Bool? = nil, configBefore: Data? = nil, configAfter: Data? = nil,
        ownershipBefore: [OwnershipSlot]? = nil, ownershipAfter: [OwnershipSlot]? = nil,
        state: RecordState? = nil, date: Date = Date()
    ) {
        self.id = UUID()
        self.date = date
        self.snapshotID = snapshotID
        self.note = note
        self.changes = changes
        self.managedAfter = managedAfter
        self.hadConfig = hadConfig
        self.configBefore = configBefore
        self.configAfter = configAfter
        self.ownershipBefore = ownershipBefore
        self.ownershipAfter = ownershipAfter
        self.state = state
    }

    /// The note of the record an uninstall (`brew uninstall`, `brew upgrade`, Uninstall FileRouter)
    /// writes when it puts every type back. It never touches the settings file.
    public static let uninstallNote = "uninstall"
    public var isUninstall: Bool { note == Self.uninstallNote }

    public var isComplete: Bool { (state ?? .complete) == .complete }
    public var isUndone: Bool { undoneAt != nil }
    /// Something is left to finish: an apply that stopped midway, a missing lsd restart, or an
    /// undo that started but didn't end.
    public var needsRecovery: Bool {
        !isUndone && (!isComplete || needsRestart == true || undoStartedAt != nil)
    }
}
