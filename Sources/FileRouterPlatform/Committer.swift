import FileRouterCore
import Foundation

public struct CommitResult: Sendable {
    /// Entries we wrote that are not on disk afterwards, and entries on disk we didn't write.
    /// Both empty means the write landed exactly and nothing else moved.
    public let missing: [HandlerEntry]
    public let unexpected: [HandlerEntry]

    public var isExact: Bool { missing.isEmpty && unexpected.isEmpty }
}

/// Re-reads, applies changes (failing if anything moved since planning), writes, and reads back.
/// Does not restart lsd; the caller does that once per batch.
struct Committer: Sendable {
    let store: HandlerStore

    init(store: HandlerStore = HandlerStore()) { self.store = store }

    func commit(_ changes: [Change]) throws -> CommitResult {
        let fresh = try store.readFromDisk()
        let next = try Planner.applying(changes, to: fresh)
        try store.write(next)
        let back = try store.readFromDisk()
        let diff = EntryDiff.compare(next, back)
        return CommitResult(missing: diff.onlyInA, unexpected: diff.onlyInB)
    }
}
