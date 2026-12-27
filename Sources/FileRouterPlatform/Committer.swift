import FileRouterCore
import Foundation

public struct CommitResult: Sendable {
    public let written: [HandlerEntry]
    /// Entries we wrote that are not on disk afterwards, and entries on disk we didn't write.
    /// Both empty means the write landed exactly and nothing else moved.
    public let missing: [HandlerEntry]
    public let unexpected: [HandlerEntry]

    public var isExact: Bool { missing.isEmpty && unexpected.isEmpty }
}

/// Re-reads, applies changes (failing if anything moved since planning), writes, and reads back.
/// Does not restart lsd; the caller does that once per batch.
public struct Committer: Sendable {
    public let store: HandlerStore

    public init(store: HandlerStore = HandlerStore()) { self.store = store }

    public func commit(_ changes: [Change]) throws -> CommitResult {
        let fresh = try store.readFromDisk()
        let next = try Planner.applying(changes, to: fresh)
        try store.write(next)
        let back = try store.readFromDisk()
        let diff = EntryDiff.compare(next, back)
        return CommitResult(written: next, missing: diff.onlyInA, unexpected: diff.onlyInB)
    }
}
