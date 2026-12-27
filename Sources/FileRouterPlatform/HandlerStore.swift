import CoreFoundation
import FileRouterCore
import Foundation

public enum HandlerStoreError: Error, CustomStringConvertible {
    case unreadable(underlying: Error)
    case synchronizeFailed

    public var description: String {
        switch self {
        case .unreadable(let e): "LaunchServices preferences file is unreadable: \(e)"
        case .synchronizeFailed: "CFPreferencesAppSynchronize returned false"
        }
    }
}

/// Reads LSHandlers from the file on disk (lsd writes it directly, so the cfprefsd cache can be stale)
/// and writes through CFPreferences (direct file edits can be overwritten by cfprefsd).
public struct HandlerStore: Sendable {
    public let paths: Paths

    public init(paths: Paths = Paths()) { self.paths = paths }

    /// Missing file means no entries. A present but unreadable file is an error, never "empty".
    public func readFromDisk() throws -> [HandlerEntry] {
        let url = paths.lsPreferencesFile
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            return try LSHandlersCodec.decode(fileData: Data(contentsOf: url))
        } catch {
            throw HandlerStoreError.unreadable(underlying: error)
        }
    }

    /// What cfprefsd currently serves. Used only to report differences from the file.
    public func readFromCache() throws -> [HandlerEntry] {
        let domain = Paths.lsDomain as CFString
        CFPreferencesAppSynchronize(domain)
        guard let value = CFPreferencesCopyAppValue(LSKeys.handlers as CFString, domain) else {
            return []
        }
        return try LSHandlersCodec.decode(handlers: value)
    }

    /// Replaces the LSHandlers key only. Never touches any other key in the domain.
    public func write(_ entries: [HandlerEntry]) throws {
        let domain = Paths.lsDomain as CFString
        let array = entries.map(\.anyValue) as CFArray
        CFPreferencesSetAppValue(LSKeys.handlers as CFString, array, domain)
        guard CFPreferencesAppSynchronize(domain) else { throw HandlerStoreError.synchronizeFailed }
    }
}
