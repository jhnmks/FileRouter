import Foundation

/// Replaces every entry matching `key` (`before`, exact raw copies) with `after`.
/// Symmetric, so the inverse is just the swap.
public struct Change: Sendable, Hashable, Codable {
    public let key: HandlerKey
    public let before: [HandlerEntry]
    public let after: [HandlerEntry]

    public init(key: HandlerKey, before: [HandlerEntry], after: [HandlerEntry]) {
        self.key = key
        self.before = before
        self.after = after
    }

    public var inverse: Change { Change(key: key, before: after, after: before) }
}

public enum PlanError: Error, Equatable, CustomStringConvertible {
    case stale(HandlerKey)
    case duplicateKey(HandlerKey)

    public var description: String {
        switch self {
        case .stale(let k): "entries for \(k) changed since the plan was made"
        case .duplicateKey(let k): "plan contains \(k) twice"
        }
    }
}

public enum Planner {
    public static func matches(_ key: HandlerKey, in entries: [HandlerEntry]) -> [HandlerEntry] {
        entries.filter { $0.key == key }
    }

    /// Same handlers, ignoring order, bundle-ID case and non-role fields.
    public static func equivalent(_ a: [HandlerEntry], _ b: [HandlerEntry]) -> Bool {
        guard a.count == b.count else { return false }
        var counts: [[String: String]: Int] = [:]
        for e in a { counts[e.roles, default: 0] += 1 }
        for e in b { counts[e.roles, default: 0] -= 1 }
        return counts.values.allSatisfy { $0 == 0 }
    }

    /// `desired[key] = bundleID` sets it; `= nil` removes all entries for it.
    public static func plan(current: [HandlerEntry], desired: [HandlerKey: String?]) -> [Change] {
        var targets: [HandlerKey: [HandlerEntry]] = [:]
        for (key, app) in desired { targets[key] = app.map { [HandlerEntry.make(key, roleAll: $0)] } ?? [] }
        return plan(current: current, targets: targets)
    }

    /// `targets[key]` is the exact list of entries the key should end up with ([] = none).
    public static func plan(current: [HandlerEntry], targets: [HandlerKey: [HandlerEntry]]) -> [Change] {
        targets.keys.sorted().compactMap { key in
            let now = matches(key, in: current)
            let after = targets[key]!
            return equivalent(now, after) ? nil : Change(key: key, before: now, after: after)
        }
    }

    /// Applies changes, keeping every other entry exactly where and how it was.
    /// Throws if the entries for any key no longer equal the change's `before`.
    public static func applying(_ changes: [Change], to entries: [HandlerEntry]) throws -> [HandlerEntry] {
        var byKey: [HandlerKey: Change] = [:]
        for c in changes {
            guard byKey[c.key] == nil else { throw PlanError.duplicateKey(c.key) }
            guard matches(c.key, in: entries) == c.before else { throw PlanError.stale(c.key) }
            byKey[c.key] = c
        }
        var emitted = Set<HandlerKey>()
        var result: [HandlerEntry] = []
        for e in entries {
            guard let k = e.key, let c = byKey[k] else {
                result.append(e)
                continue
            }
            // The replacement takes the place of the first matching entry.
            if emitted.insert(k).inserted { result += c.after }
        }
        for c in changes where !emitted.contains(c.key) { result += c.after }
        return result
    }
}

public struct Conflict: Sendable, Hashable {
    public let key: HandlerKey
    public let expected: [HandlerEntry]
    public let found: [HandlerEntry]
}

public struct UndoPlan: Sendable {
    public let changes: [Change]
    public let conflicts: [Conflict]
    public let alreadyReverted: [HandlerKey]
}

public enum Undo {
    /// Reverses only what FileRouter did. A key that something else changed since is reported, not touched.
    public static func plan(reverting applied: [Change], current: [HandlerEntry]) -> UndoPlan {
        var changes: [Change] = []
        var conflicts: [Conflict] = []
        var reverted: [HandlerKey] = []
        for c in applied {
            let now = Planner.matches(c.key, in: current)
            if Planner.equivalent(now, c.after) {
                changes.append(Change(key: c.key, before: now, after: c.before))
            } else if Planner.equivalent(now, c.before) {
                reverted.append(c.key)
            } else {
                conflicts.append(Conflict(key: c.key, expected: c.after, found: now))
            }
        }
        return UndoPlan(changes: changes, conflicts: conflicts, alreadyReverted: reverted)
    }
}

public enum EntryDiff {
    /// Multiset difference of exact raw entries; order is ignored.
    public static func compare(_ a: [HandlerEntry], _ b: [HandlerEntry])
        -> (onlyInA: [HandlerEntry], onlyInB: [HandlerEntry])
    {
        var remaining: [HandlerEntry: Int] = [:]
        for e in b { remaining[e, default: 0] += 1 }
        var onlyA: [HandlerEntry] = []
        for e in a {
            if let n = remaining[e], n > 0 { remaining[e] = n - 1 } else { onlyA.append(e) }
        }
        let onlyB = b.filter { e in
            guard let n = remaining[e], n > 0 else { return false }
            remaining[e] = n - 1
            return true
        }
        return (onlyA, onlyB)
    }
}
