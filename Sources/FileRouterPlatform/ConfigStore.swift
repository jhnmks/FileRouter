import FileRouterCore
import Foundation

public enum ConfigError: FileRouterError, Equatable {
    /// The file (or the link to it) exists but can't be read.
    case unreadable(String)
    /// The file was read but isn't a valid settings file.
    case invalid(String)

    public var description: String {
        switch self {
        case .unreadable(let why): "Your settings file can't be read: \(why)"
        case .invalid(let why): "Your settings file has a mistake in it: \(why)"
        }
    }
}

public struct ConfigStore: Sendable {
    public let paths: Paths

    public init(paths: Paths = Paths()) { self.paths = paths }

    /// Missing file means defaults. An unreadable or invalid file throws `ConfigError`, so callers
    /// never mistake it for "no settings".
    public func load() throws -> RouterConfig {
        guard let data = try readRaw() else { return RouterConfig() }
        return try Self.decode(data)
    }

    public static func decode(_ data: Data) throws -> RouterConfig {
        let config: RouterConfig
        do {
            config = try JSONDecoder().decode(RouterConfig.self, from: data)
        } catch let DecodingError.dataCorrupted(context) {
            throw ConfigError.invalid(context.underlyingError?.localizedDescription ?? context.debugDescription)
        } catch let DecodingError.typeMismatch(_, context), let DecodingError.valueNotFound(_, context) {
            throw ConfigError.invalid(Self.describe(context))
        } catch let DecodingError.keyNotFound(key, _) {
            throw ConfigError.invalid("missing \"\(key.stringValue)\"")
        } catch {
            throw ConfigError.invalid(error.localizedDescription)
        }
        // A newer FileRouter may mean something different by the same keys: don't guess.
        guard config.version <= RouterConfig.currentVersion else {
            throw ConfigError.invalid("it was written by a newer FileRouter (format \(config.version)). Update FileRouter.")
        }
        return config
    }

    private static func describe(_ context: DecodingError.Context) -> String {
        let path = context.codingPath.map(\.stringValue).joined(separator: ".")
        return path.isEmpty ? context.debugDescription : "\"\(path)\": \(context.debugDescription)"
    }

    /// The file's bytes. nil only when there is no file and no link at that path.
    /// Any other problem (permissions, a folder, a link to a missing file, a file not downloaded) throws.
    public func readRaw() throws -> Data? {
        let url = paths.configFile
        let isLink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile && !isLink {
            return nil
        } catch {
            if isLink { throw ConfigError.unreadable("it's a link to a file that can't be reached.") }
            throw ConfigError.unreadable(error.localizedDescription)
        }
    }

    /// Where writes go: the link's target, so a config kept in a dotfiles folder stays linked.
    var writeTarget: URL {
        let url = paths.configFile
        guard let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) else { return url }
        return URL(fileURLWithPath: dest, relativeTo: url.deletingLastPathComponent()).standardizedFileURL
    }

    /// The bytes `save(config)` would write. Keeps keys we don't know, so newer versions don't lose
    /// settings. Refuses to replace a file it can't read or parse.
    public func encoded(_ config: RouterConfig) throws -> Data {
        try Self.encoded(config, merging: readRaw())
    }

    /// `existing` is the current file's bytes (nil: no file). Pure, so it can run from cached data.
    public static func encoded(_ config: RouterConfig, merging existing: Data?) throws -> Data {
        var root: [String: Any] = [:]
        if let data = existing {
            guard let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ConfigError.invalid("it isn't a JSON object, so FileRouter won't overwrite it.")
            }
            root = existing
        }
        let ours = try JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any] ?? [:]
        root.merge(ours) { _, new in new }
        if config.editor == nil { root["editor"] = nil }
        return try JSONSerialization.data(
            withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    public func save(_ config: RouterConfig) throws {
        try write(encoded(config))
    }

    /// Writes exact bytes to the file (or its link target), creating the folder if needed.
    public func write(_ data: Data) throws {
        let target = writeTarget
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target, options: .atomic)
    }

    /// Puts back exact bytes, or removes the file if there was none.
    public func restore(_ data: Data?) throws {
        if let data {
            try write(data)
        } else {
            try remove()
        }
    }

    /// Whether the settings path is a link (for example into a dotfiles folder).
    var isLink: Bool {
        (try? paths.configFile.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
    }

    /// Removes the settings file. If it's a link, only the link goes: the file it points to (in a
    /// dotfiles folder) is left alone and returned, so the user can be told where it is. A dead
    /// link is never left behind, because reading one is an error (review 2, M16).
    @discardableResult
    public func remove() throws -> URL? {
        let fm = FileManager.default
        if isLink {
            let target = writeTarget
            try fm.removeItem(at: paths.configFile)
            return fm.fileExists(atPath: target.path) ? target : nil
        }
        if fm.fileExists(atPath: paths.configFile.path) { try fm.removeItem(at: paths.configFile) }
        return nil
    }

    private func backupURL() throws -> URL {
        let dir = paths.configBackupsDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
            .replacingOccurrences(of: ":", with: "-")
        var url = dir.appending(path: "config-\(stamp).json")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appending(path: "config-\(stamp)-\(n).json")
            n += 1
        }
        return url
    }

    /// Saves `data` (the current file's bytes) as a backup and returns where.
    public func backupCopy(_ data: Data) throws -> URL {
        let dest = try backupURL()
        try data.write(to: dest, options: .atomic)
        return dest
    }

    public struct StartOver: Sendable {
        /// Where a copy of the old file was saved (nil if it couldn't be read at all).
        public let backup: URL?
        /// For a linked file: the file in the dotfiles folder, which is left where it is.
        public let linkedFile: URL?
    }

    /// "Start Over": saves a copy of an unreadable or broken file in the backups folder, then removes
    /// it. A linked file stays in its folder and only the link goes, so a second Start Over (or a
    /// dead link) can't fail (review 2, M16).
    public func backupAndRemove() throws -> StartOver {
        let fm = FileManager.default
        var backup: URL?
        if fm.isReadableFile(atPath: writeTarget.path) {
            let dest = try backupURL()
            try fm.copyItem(at: writeTarget, to: dest)
            backup = dest
        }
        let linked = try remove()
        return StartOver(backup: backup, linkedFile: linked)
    }
}

public enum FileHead {
    /// The first bytes of a regular file, or nil if it can't be read. Pipes, devices and sockets
    /// are never opened: reading them could block forever.
    public static func read(_ url: URL) -> Data? {
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        do {
            return try handle.read(upToCount: Sniffer.defaultLimit) ?? Data()  // nil means EOF: an empty file
        } catch {
            return nil
        }
    }

}
