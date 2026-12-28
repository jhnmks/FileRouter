import CoreFoundation
import FileRouterCore
import Foundation

public enum HandlerStoreError: Error, CustomStringConvertible {
    case unreadable(underlying: Error)
    case synchronizeFailed
    case cacheDisagrees(cacheCount: Int)

    public var description: String {
        switch self {
        case .unreadable(let e): "The LaunchServices settings file can't be read: \(e.localizedDescription)"
        case .synchronizeFailed: "macOS didn't save the new settings (CFPreferencesAppSynchronize failed)."
        case .cacheDisagrees(let n):
            "The LaunchServices settings file looks empty, but macOS still reports \(n) entries. Nothing was written."
        }
    }
}

/// Reads LSHandlers from the file on disk (lsd writes it directly, so the cfprefsd cache can be stale)
/// and writes through CFPreferences (direct file edits can be overwritten by cfprefsd).
///
/// With a non-system `Paths` (tests), reads and writes stay inside that folder: the plist file is
/// read and written directly, and CFPreferences is never touched.
public struct HandlerStore: Sendable {
    public let paths: Paths

    public init(paths: Paths = Paths()) { self.paths = paths }

    /// Only "no such file" means no entries. Any other error (permissions, unreachable folder,
    /// malformed plist) throws, because writing back an empty list would delete every handler.
    public func readFromDisk() throws -> [HandlerEntry] {
        let data: Data
        do {
            data = try Data(contentsOf: paths.lsPreferencesFile)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        } catch {
            throw HandlerStoreError.unreadable(underlying: error)
        }
        do {
            return try LSHandlersCodec.decode(fileData: data)
        } catch {
            throw HandlerStoreError.unreadable(underlying: error)
        }
    }

    /// What cfprefsd currently serves. Used to report differences from the file.
    public func readFromCache() throws -> [HandlerEntry] {
        guard paths.isSystem else { return try readFromDisk() }
        let domain = Paths.lsDomain as CFString
        CFPreferencesAppSynchronize(domain)
        guard let value = CFPreferencesCopyAppValue(LSKeys.handlers as CFString, domain) else {
            return []
        }
        return try LSHandlersCodec.decode(handlers: value)
    }

    /// Replaces the LSHandlers key only. Never touches any other key in the domain.
    /// Internal: only `Engine` writes, so every write has a lock, a snapshot and an undo record.
    func write(_ entries: [HandlerEntry]) throws {
        guard paths.isSystem else { return try writeFile(entries) }
        // An empty file next to a non-empty cache means the file wasn't really read. Writing now
        // would drop every other app's entry.
        if try readFromDisk().isEmpty, let cached = try? readFromCache(), !cached.isEmpty {
            throw HandlerStoreError.cacheDisagrees(cacheCount: cached.count)
        }
        let domain = Paths.lsDomain as CFString
        let array = entries.map(\.anyValue) as CFArray
        CFPreferencesSetAppValue(LSKeys.handlers as CFString, array, domain)
        guard CFPreferencesAppSynchronize(domain) else { throw HandlerStoreError.synchronizeFailed }
    }

    /// Test mode: write the plist inside the test folder, keeping its other keys.
    private func writeFile(_ entries: [HandlerEntry]) throws {
        let url = paths.lsPreferencesFile
        var root: [String: Any] = [:]
        if let data = try? Data(contentsOf: url),
            let existing = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        {
            root = existing
        }
        root[LSKeys.handlers] = entries.map(\.anyValue)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        try data.write(to: url, options: .atomic)
    }
}
