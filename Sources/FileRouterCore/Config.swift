import Foundation

public enum BinaryAction: String, Sendable, Codable, CaseIterable {
    /// Show the file in Finder (default).
    case reveal
    /// Open in the same app as text files.
    case editor
    /// Open in TextEdit. (Stored as "original" for older settings files.)
    case original
}

/// `~/.config/filerouter/config.json`: what the user wants. Every field is optional in the file.
public struct RouterConfig: Sendable, Equatable {
    public static let fallbackEditor = "com.apple.TextEdit"
    /// The settings file format this version reads and writes.
    public static let currentVersion = 1

    public var version: Int
    /// Editor for files without an extension when that category has no app (kept for older files).
    /// nil: whatever macOS opens plain text with (owner decision D4).
    public var editor: String?
    public var binaryAction: BinaryAction
    /// Group ID -> bundle ID. A missing group is not managed: macOS decides.
    public var groups: [String: String]
    /// Extension -> bundle ID, overriding its group.
    public var overrides: [String: String]
    /// Group ID -> extensions the user added.
    public var custom: [String: [String]]
    /// Extensions left to macOS even though their group has an app ("Not Set" on the row).
    public var excluded: Set<String>

    public init(
        version: Int = 1, editor: String? = nil, binaryAction: BinaryAction = .reveal,
        groups: [String: String] = [:], overrides: [String: String] = [:], custom: [String: [String]] = [:],
        excluded: Set<String> = []
    ) {
        self.version = version
        self.editor = editor
        self.binaryAction = binaryAction
        self.groups = groups
        self.overrides = overrides
        self.custom = custom
        self.excluded = excluded
    }

    /// Where the helper sends text files. nil: macOS's default app for plain text.
    public var helperEditor: String? { groups[Catalog.noExtensionID] ?? editor }

    /// Any app chosen, or any extension set to Not Set.
    public var hasChoices: Bool { !groups.isEmpty || !overrides.isEmpty || !excluded.isEmpty }

    /// Built-in extensions of a group plus the ones the user added, without duplicates.
    public func extensions(of group: TypeGroup) -> [String] {
        var seen = Set<String>()
        return (group.extensions + (custom[group.id] ?? [])).filter { seen.insert($0).inserted }
    }

    /// Lowercase, no leading dots, letters/digits/-/_/+ only, at most 32 characters. nil if invalid.
    public static func normalizeExtension(_ raw: String) -> String? {
        var ext = raw.trimmingCharacters(in: .whitespaces).lowercased()
        while ext.hasPrefix(".") { ext.removeFirst() }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-_+")
        guard !ext.isEmpty, ext.count <= 32, ext.allSatisfy(allowed.contains), ext.first != "-" else { return nil }
        return ext
    }

    /// The config with every extension lowercased and validated, and unknown categories dropped.
    /// A hand-edited file can't get past the checks with uppercase or empty names.
    public func normalized() -> (config: RouterConfig, issues: [String]) {
        var issues: [String] = []
        var out = self
        let known = Set(Catalog.groups.map(\.id))
        let readOnlyExts = Set(Catalog.groups.filter(\.isReadOnly).flatMap(\.extensions))
        func ext(_ raw: String, _ context: String) -> String? {
            guard let e = Self.normalizeExtension(raw) else {
                issues.append("Ignored \(context) \"\(raw)\": not a valid extension.")
                return nil
            }
            if readOnlyExts.contains(e) {
                issues.append("Ignored \(context) .\(e): FileRouter doesn't change disk images or installers.")
                return nil
            }
            return e
        }
        out.groups = [:]
        for (id, app) in groups {
            let key = id.lowercased()
            guard known.contains(key), Catalog.group(key)?.isReadOnly == false else {
                issues.append("Ignored unknown or view-only category \"\(id)\".")
                continue
            }
            guard !app.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            out.groups[key] = app
        }
        out.overrides = [:]
        for (raw, app) in overrides.sorted(by: { $0.key < $1.key }) {
            if let e = ext(raw, "extension setting"), !app.trimmingCharacters(in: .whitespaces).isEmpty {
                out.overrides[e] = app
            }
        }
        out.excluded = Set(excluded.compactMap { ext($0, "Not Set extension") })
        out.custom = [:]
        for (id, list) in custom {
            let key = id.lowercased()
            guard known.contains(key), Catalog.group(key)?.isReadOnly == false, key != Catalog.noExtensionID else {
                issues.append("Ignored extensions added to unknown or view-only category \"\(id)\".")
                continue
            }
            var seen = Set<String>()
            let exts = list.compactMap { ext($0, "added extension") }.filter { seen.insert($0).inserted }
            if !exts.isEmpty { out.custom[key] = exts }
        }
        // Added by hand to a category although another one has it built in (for example .ts, which
        // is in Source Code since 1.3). One type opens in one app, so the built-in one wins.
        for group in Catalog.groups {
            for e in out.custom[group.id] ?? [] {
                guard let home = Catalog.groups.first(where: { $0.id != group.id && $0.extensions.contains(e) }) else { continue }
                issues.append(".\(e) is added to \(group.title), but it's already in \(home.title) and follows that category. You can remove it from \(group.title).")
            }
        }
        return (out, issues)
    }
}

extension RouterConfig: Codable {
    private enum Keys: String, CodingKey { case version, editor, binaryAction, groups, overrides, custom, excluded }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(
            version: try c.decodeIfPresent(Int.self, forKey: .version) ?? 1,
            editor: try c.decodeIfPresent(String.self, forKey: .editor),
            binaryAction: try c.decodeIfPresent(BinaryAction.self, forKey: .binaryAction) ?? .reveal,
            groups: try c.decodeIfPresent([String: String].self, forKey: .groups) ?? [:],
            overrides: try c.decodeIfPresent([String: String].self, forKey: .overrides) ?? [:],
            custom: try c.decodeIfPresent([String: [String]].self, forKey: .custom) ?? [:],
            excluded: Set(try c.decodeIfPresent([String].self, forKey: .excluded) ?? []))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(version, forKey: .version)
        try c.encodeIfPresent(editor, forKey: .editor)
        try c.encode(binaryAction, forKey: .binaryAction)
        try c.encode(groups, forKey: .groups)
        try c.encode(overrides, forKey: .overrides)
        try c.encode(custom, forKey: .custom)
        try c.encode(excluded.sorted(), forKey: .excluded)
    }
}
