import FileRouterCore
import Foundation

@testable import FileRouterPlatform

/// A temporary home folder with stubbed system hooks. Nothing here can reach the real
/// LaunchServices settings, lsd or helper registration.
final class Sandbox: @unchecked Sendable {
    let home: URL
    let paths: Paths
    private let lock = NSLock()
    private var _restarts = 0
    private var _registered: URL?
    /// Make the next lsd restart fail.
    var failRestart = false

    init() throws {
        home = FileManager.default.temporaryDirectory.appending(path: "filerouter-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        paths = Paths(home: home)
        precondition(!paths.isSystem, "test sandbox must not be the real home folder")
    }

    deinit { try? FileManager.default.removeItem(at: home) }

    var restarts: Int { lock.withLock { _restarts } }

    var hooks: SystemHooks {
        SystemHooks(
            restartLSD: { [self] in
                try lock.withLock {
                    if failRestart { failRestart = false; throw LSDError.killallFailed(1) }
                    _restarts += 1
                }
            },
            registerHelper: { [self] url in lock.withLock { _registered = url }; return true },
            registeredHelper: { [self] in lock.withLock { _registered } },
            wait: { _ in },
            setDefault: { [paths] bundleID, uti in
                // Like macOS saying yes: one entry for the type.
                let store = HandlerStore(paths: paths)
                let key = HandlerKey.type(uti)
                let others = try store.readFromDisk().filter { $0.key != key }
                try store.write(others + [HandlerEntry.make(key, roleAll: bundleID)])
            })
    }

    /// Resolver that reads the sandbox plist: an entry's RoleAll wins, otherwise "com.apple.textedit".
    var resolver: AppResolver {
        let store = HandlerStore(paths: paths)
        return { urls in
            let entries = (try? store.readFromDisk()) ?? []
            return urls.map { url in
                let ext = url.pathExtension.lowercased()
                let key: HandlerKey = ext.isEmpty ? Desired.noExtensionKey : (TypeResolver.key(for: ext) ?? .fileExtension(ext))
                return Planner.matches(key, in: entries).first?.roleAll ?? "com.apple.textedit"
            }
        }
    }

    func engine(helper: URL? = nil) -> Engine {
        Engine(paths: paths, helperAppURL: helper, resolver: resolver, hooks: hooks)
    }

    func seed(_ entries: [HandlerEntry]) throws {
        try HandlerStore(paths: paths).write(entries)
    }

    func entries() throws -> [HandlerEntry] { try HandlerStore(paths: paths).readFromDisk() }

    func writeConfig(_ text: String) throws {
        try FileManager.default.createDirectory(
            at: paths.configFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: paths.configFile)
    }
}
