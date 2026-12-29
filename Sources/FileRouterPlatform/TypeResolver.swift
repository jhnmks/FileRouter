import FileRouterCore
import Foundation
import UniformTypeIdentifiers

public struct ResolvedFormat: Sendable, Hashable {
    public let ext: String
    public let key: HandlerKey
    public let uti: String
    /// No installed app declares it; macOS made up a `dyn.*` type. Set by extension.
    public let isDynamic: Bool
    /// Other types that share this extension (e.g. .ts is TypeScript and MPEG video).
    public let otherTypes: [String]
}

public enum TypeResolver {
    public static func resolve(_ ext: String) -> ResolvedFormat? {
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return nil }
        let others = UTType.types(tag: ext, tagClass: .filenameExtension, conformingTo: nil)
            .map(\.identifier).filter { $0 != type.identifier && !$0.hasPrefix("dyn.") }
        return ResolvedFormat(
            ext: ext, key: type.isDynamic ? .fileExtension(ext) : .type(type.identifier),
            uti: type.identifier, isDynamic: type.isDynamic, otherTypes: others)
    }

    /// Extension -> key, or nil if FileRouter must not touch it.
    public static func key(for ext: String) -> HandlerKey? {
        if ext.isEmpty { return Desired.noExtensionKey }
        guard let ext = RouterConfig.normalizeExtension(ext), TypeGuard.reason(forExtension: ext) == nil else {
            return nil
        }
        return resolve(ext)?.key
    }

    /// An extension whose probe file exercises this key ("" = no extension).
    public static func probeExtension(for key: HandlerKey) -> String? {
        switch key {
        case Desired.noExtensionKey: ""
        case .tag(let tag, let cls) where cls == LSKeys.filenameExtension: tag
        case .tag: nil
        case .contentType(let id): UTType(id)?.preferredFilenameExtension
        }
    }

    public static let noExtensionLabel = "Files without an extension"

    /// The one label for a type everywhere (review 2, B11): "Files without an extension", the
    /// extensions that led to it (".yml  .yaml"), ".py" from macOS, or the identifier.
    public static func label(for key: HandlerKey, extensions: [String] = []) -> String {
        if key == Desired.noExtensionKey { return noExtensionLabel }
        let exts = extensions.filter { !$0.isEmpty }
        if !exts.isEmpty { return exts.map { "." + $0 }.joined(separator: "  ") }
        if let ext = probeExtension(for: key), !ext.isEmpty { return "." + ext }
        return key.description
    }

    /// Label for one extension ("" = files without an extension).
    public static func label(ext: String) -> String { ext.isEmpty ? noExtensionLabel : "." + ext }
}
