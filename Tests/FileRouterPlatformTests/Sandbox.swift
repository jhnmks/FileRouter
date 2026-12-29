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
    private var _unregistered: [URL] = []
    /// Make the next lsd restart fail.
    var failRestart = false
    /// Registering the helper is accepted, but macOS keeps the old one (review 2, H6).
    var registrationHasNoEffect = false
    /// What a double-click opens when there is no entry ("macOS's choice").
    var macOSDefault = "com.apple.textedit"
    /// Apps that were deleted: a double-click falls back to `macOSDefault`.
    var deletedApps: Set<String> = []

    init() throws {
        home = FileManager.default.temporaryDirectory.appending(path: "filerouter-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        paths = Paths(home: home)
        precondition(!paths.isSystem, "test sandbox must not be the real home folder")
    }

    deinit { try? FileManager.default.removeItem(at: home) }

    var restarts: Int { lock.withLock { _restarts } }
    var unregistered: [URL] { lock.withLock { _unregistered } }

    /// Pretend macOS has the helper registered at `url`.
    func register(_ url: URL?) { lock.withLock { _registered = url } }

    var hooks: SystemHooks {
        SystemHooks(
            restartLSD: { [self] in
                try lock.withLock {
                    if failRestart { failRestart = false; throw LSDError.killallFailed(1) }
                    _restarts += 1
                }
            },
            registerHelper: { [self] url in
                lock.withLock { if !registrationHasNoEffect { _registered = url } }
                return true
            },
            registeredHelper: { [self] in lock.withLock { _registered } },
            wait: { _ in },
            setDefault: { [paths] bundleID, uti in
                // Like macOS saying yes: one entry for the type.
                let store = HandlerStore(paths: paths)
                let key = HandlerKey.type(uti)
                let others = try store.readFromDisk().filter { $0.key != key }
                try store.write(others + [HandlerEntry.make(key, roleAll: bundleID)])
            },
            unregister: { [self] url in
                lock.withLock {
                    _unregistered.append(url)
                    if let r = _registered, r.path == url.path { _registered = nil }
                }
                return true
            })
    }

    /// Resolver that reads the sandbox plist: an entry's RoleAll wins (unless that app was deleted),
    /// otherwise `macOSDefault`.
    var resolver: AppResolver {
        let store = HandlerStore(paths: paths)
        return { [self] urls in
            let entries = (try? store.readFromDisk()) ?? []
            let (fallback, deleted) = lock.withLock { (macOSDefault, deletedApps) }
            return urls.map { url in
                let ext = url.pathExtension.lowercased()
                let key: HandlerKey = ext.isEmpty ? Desired.noExtensionKey : (TypeResolver.key(for: ext) ?? .fileExtension(ext))
                guard let app = Planner.matches(key, in: entries).first?.roleAll?.lowercased(), !deleted.contains(app)
                else { return fallback }
                return app
            }
        }
    }

    /// No real waiting in tests (review 2, B14).
    func engine(helper: URL? = nil) -> Engine {
        var e = Engine(paths: paths, helperAppURL: helper, resolver: resolver, hooks: hooks)
        e.verifyTimeout = 0
        e.restoreCheckTimeout = 0
        e.helperRegistrationWait = 0
        return e
    }

    /// A helper inside a fake FileRouter.app in the sandbox (exists on disk).
    func makeHelper(at relative: String = "Apps/FileRouter.app") throws -> URL {
        let url = home.appending(path: relative).appending(path: "Contents/Helpers/FileRouter Helper.app")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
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
