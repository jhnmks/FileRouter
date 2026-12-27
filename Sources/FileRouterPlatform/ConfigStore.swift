import FileRouterCore
import Foundation

public struct ConfigStore: Sendable {
    public let paths: Paths

    public init(paths: Paths = Paths()) { self.paths = paths }

    /// Missing file means defaults. A malformed file throws, so callers can choose a safe behaviour.
    public func load() throws -> RouterConfig {
        guard let data = rawData() else { return RouterConfig() }
        return try JSONDecoder().decode(RouterConfig.self, from: data)
    }

    public func rawData() -> Data? {
        try? Data(contentsOf: paths.configFile)
    }

    /// Writes our fields and keeps any keys we don't know, so newer versions don't lose settings.
    public func save(_ config: RouterConfig) throws {
        var root: [String: Any] = [:]
        if let data = rawData(), let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            root = existing
        }
        let ours = try JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any] ?? [:]
        root.merge(ours) { _, new in new }
        let data = try JSONSerialization.data(
            withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try FileManager.default.createDirectory(
            at: paths.configFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: paths.configFile, options: .atomic)
    }

    /// Puts back exact bytes, or removes the file if there was none.
    public func restore(_ data: Data?) throws {
        if let data {
            try data.write(to: paths.configFile, options: .atomic)
        } else if FileManager.default.fileExists(atPath: paths.configFile.path) {
            try FileManager.default.removeItem(at: paths.configFile)
        }
    }
}

public enum FileHead {
    /// The first `limit` bytes of a file, or nil if it can't be read.
    public static func read(_ url: URL, limit: Int = Sniffer.defaultLimit) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        do {
            return try handle.read(upToCount: limit) ?? Data()  // nil means EOF: an empty file
        } catch {
            return nil
        }
    }

    public static func kind(of url: URL) -> ContentKind {
        guard let head = read(url) else { return .unreadable }
        return Sniffer.classify(head)
    }
}
