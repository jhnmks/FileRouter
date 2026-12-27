import Foundation

public enum BinaryAction: String, Sendable, Codable, CaseIterable {
    /// Show the file in Finder (default).
    case reveal
    /// Open in the same app as text files.
    case editor
    /// Open in the app that handled files without an extension before FileRouter (TextEdit).
    case original
}

/// `~/.config/filerouter/config.json`: what the user wants. Every field is optional in the file.
public struct RouterConfig: Sendable, Equatable {
    public static let defaultEditor = "dev.zed.Zed"
    public static let fallbackEditor = "com.apple.TextEdit"

    public var version: Int
    /// Editor for files without an extension when that group has no app set (kept for older files).
    public var editor: String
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
        version: Int = 1, editor: String = defaultEditor, binaryAction: BinaryAction = .reveal,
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

    /// Where the helper sends text files.
    public var helperEditor: String { groups[Catalog.noExtensionID] ?? editor }

    /// Built-in extensions of a group plus the ones the user added, without duplicates.
    public func extensions(of group: TypeGroup) -> [String] {
        var seen = Set<String>()
        return (group.extensions + (custom[group.id] ?? [])).filter { seen.insert($0).inserted }
    }
}

extension RouterConfig: Codable {
    private enum Keys: String, CodingKey { case version, editor, binaryAction, groups, overrides, custom, excluded }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(
            version: try c.decodeIfPresent(Int.self, forKey: .version) ?? 1,
            editor: try c.decodeIfPresent(String.self, forKey: .editor) ?? Self.defaultEditor,
            binaryAction: try c.decodeIfPresent(BinaryAction.self, forKey: .binaryAction) ?? .reveal,
            groups: try c.decodeIfPresent([String: String].self, forKey: .groups) ?? [:],
            overrides: try c.decodeIfPresent([String: String].self, forKey: .overrides) ?? [:],
            custom: try c.decodeIfPresent([String: [String]].self, forKey: .custom) ?? [:],
            excluded: Set(try c.decodeIfPresent([String].self, forKey: .excluded) ?? []))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(version, forKey: .version)
        try c.encode(editor, forKey: .editor)
        try c.encode(binaryAction, forKey: .binaryAction)
        try c.encode(groups, forKey: .groups)
        try c.encode(overrides, forKey: .overrides)
        try c.encode(custom, forKey: .custom)
        try c.encode(excluded.sorted(), forKey: .excluded)
    }
}
