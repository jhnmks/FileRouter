import Foundation

public enum LSKeys {
    public static let handlers = "LSHandlers"
    public static let contentType = "LSHandlerContentType"
    public static let contentTag = "LSHandlerContentTag"
    public static let contentTagClass = "LSHandlerContentTagClass"
    public static let roleAll = "LSHandlerRoleAll"
    public static let preferredVersions = "LSHandlerPreferredVersions"
    public static let rolePrefix = "LSHandlerRole"
    public static let filenameExtension = "public.filename-extension"
}

/// What an LSHandlers entry is about. Values are lowercased, because UTIs, tags and bundle IDs
/// are matched case-insensitively by LaunchServices.
public enum HandlerKey: Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    case contentType(String)
    case tag(String, tagClass: String)

    public static func type(_ identifier: String) -> HandlerKey {
        .contentType(identifier.lowercased())
    }

    public static func fileExtension(_ ext: String) -> HandlerKey {
        .tag(ext.lowercased(), tagClass: LSKeys.filenameExtension)
    }

    public var description: String {
        switch self {
        case .contentType(let t): t
        case .tag(let t, let c) where c == LSKeys.filenameExtension: ".\(t)"
        case .tag(let t, let c): "\(c):\(t)"
        }
    }

    public static func < (a: HandlerKey, b: HandlerKey) -> Bool { a.description < b.description }
}

/// One LSHandlers dictionary, kept whole. Only the key and roles are interpreted.
public struct HandlerEntry: Sendable, Hashable, Codable {
    public var raw: [String: PlistValue]

    public init(raw: [String: PlistValue]) { self.raw = raw }

    public init?(any value: Any) {
        guard case .dict(let d)? = PlistValue(any: value) else { return nil }
        raw = d
    }

    public var anyValue: [String: Any] { raw.mapValues(\.anyValue) }

    /// nil for entries FileRouter doesn't manage (URL schemes, unknown shapes). Those are kept as-is.
    public var key: HandlerKey? {
        if let t = raw[LSKeys.contentType]?.stringValue { return .type(t) }
        if let tag = raw[LSKeys.contentTag]?.stringValue,
            let cls = raw[LSKeys.contentTagClass]?.stringValue
        {
            return .tag(tag.lowercased(), tagClass: cls.lowercased())
        }
        return nil
    }

    /// All role assignments (RoleAll, RoleViewer, RoleEditor, ...), bundle IDs lowercased.
    public var roles: [String: String] {
        var result: [String: String] = [:]
        for (k, v) in raw where k.hasPrefix(LSKeys.rolePrefix) {
            if let s = v.stringValue { result[k] = s.lowercased() }
        }
        return result
    }

    public var roleAll: String? { raw[LSKeys.roleAll]?.stringValue }

    /// The entry shape tested on the owner's Mac (docs/MACOS-NOTES.md).
    public static func make(_ key: HandlerKey, roleAll bundleID: String) -> HandlerEntry {
        var raw: [String: PlistValue] = [
            LSKeys.roleAll: .string(bundleID.lowercased()),
            LSKeys.preferredVersions: .dict([LSKeys.roleAll: .string("-")]),
        ]
        switch key {
        case .contentType(let t):
            raw[LSKeys.contentType] = .string(t)
        case .tag(let t, let c):
            raw[LSKeys.contentTag] = .string(t)
            raw[LSKeys.contentTagClass] = .string(c)
        }
        return HandlerEntry(raw: raw)
    }
}

extension HandlerEntry: CustomStringConvertible {
    public var description: String { PlistValue.dict(raw).description }
}

public enum LSHandlersCodecError: Error, Equatable, CustomStringConvertible {
    case notADictionary
    case handlersNotAnArray
    case entryNotADictionary(index: Int)

    public var description: String {
        switch self {
        case .notADictionary: "preferences file root is not a dictionary"
        case .handlersNotAnArray: "LSHandlers is not an array"
        case .entryNotADictionary(let i): "LSHandlers entry \(i) is not a dictionary"
        }
    }
}

public enum LSHandlersCodec {
    /// Parses a whole preferences file. Throws instead of dropping anything it can't read,
    /// because writing back a partial list would delete handlers.
    public static func decode(fileData data: Data) throws -> [HandlerEntry] {
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        guard let root = plist as? [String: Any] else { throw LSHandlersCodecError.notADictionary }
        guard let handlers = root[LSKeys.handlers] else { return [] }
        return try decode(handlers: handlers)
    }

    public static func decode(handlers value: Any) throws -> [HandlerEntry] {
        guard let array = value as? [Any] else { throw LSHandlersCodecError.handlersNotAnArray }
        return try array.enumerated().map { i, item in
            guard let entry = HandlerEntry(any: item) else {
                throw LSHandlersCodecError.entryNotADictionary(index: i)
            }
            return entry
        }
    }
}
