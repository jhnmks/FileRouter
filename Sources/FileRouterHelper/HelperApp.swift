import AppKit
import FileRouterCore
import FileRouterPlatform
import os
import Synchronization
import UniformTypeIdentifiers

/// Started by macOS when it has a file for us. Sends each file on, then quits.
/// No window, no Dock icon (LSUIElement), never runs in the background.
@main
@MainActor
final class HelperDelegate: NSObject, NSApplicationDelegate {
    /// Idle time before quitting. Quitting at once loses files opened right after (-600).
    static let idleExit: Duration = .milliseconds(800)

    /// Longest the helper waits to read a file's first bytes (a slow network disk) before treating
    /// it as unreadable (then the editor shows its own error if it really can't be read).
    nonisolated static let readTimeout: Double = 3

    private let log = Logger(subsystem: Identity.helperBundleID, category: "route")
    private var pending = 0
    private var batchCount = 0
    private var exitTask: Task<Void, Never>?

    static func main() {
        let app = NSApplication.shared
        let delegate = HelperDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Launched with no file (someone double-clicked the helper): quit after the idle delay.
        // Files passed at launch arrive before this, so a batch may already be running.
        scheduleExit()
    }

    /// May be called several times before we quit; each call is one batch.
    func application(_ application: NSApplication, open urls: [URL]) {
        exitTask?.cancel()
        pending += 1
        batchCount += 1
        let batch = batchCount

        let config = loadConfig()
        // Fallback apps are looked up only when a file needs them, once per batch (review 2, B12).
        let textEditor = Lazy { Self.systemTextEditor() }
        let router = Router(
            config: config ?? RouterConfig(), helperBundleID: Identity.helperBundleID,
            systemTextEditorLookup: { textEditor.value })
        let installed: (String) -> Bool = { LaunchServicesControl.appURL(bundleID: $0) != nil }
        let originalVideoApp = Lazy { Self.originalTSApp() }
        let systemVideoApp = Lazy { Self.systemMovieApp() }

        Task {
            var byApp: [String: [URL]] = [:]
            var reveal: [URL] = []
            for url in urls {
                guard url.isFileURL else {
                    log.info("batch \(batch): ignored non-file URL (scheme \(url.scheme ?? "-", privacy: .public))")
                    continue
                }
                // Read off the main thread, with a time limit, so a slow disk can't freeze the helper.
                let (kind, isVideo) = await Self.inspect(url)
                let decision: RouteDecision
                if config == nil {
                    // A broken settings file must not lose or misroute files: show them in Finder.
                    decision = .reveal(reason: .brokenConfig)
                } else if let route = Catalog.smartRoutes[url.pathExtension.lowercased()] {
                    // .ts: video to a video app (never a text editor), TypeScript to the Source Code
                    // app, anything else per "Files that aren't text" (review 2, H8).
                    decision = router.decideSmart(
                        route, kind: kind, isVideo: isVideo,
                        originalVideoApp: { originalVideoApp.value }, systemVideoApp: { systemVideoApp.value },
                        isInstalled: installed)
                } else {
                    decision = router.decide(kind, isInstalled: installed)
                }
                log.info("batch \(batch): \(url.lastPathComponent, privacy: .private) kind=\(kind.rawValue, privacy: .public) video=\(isVideo, privacy: .public) -> \(decision.description, privacy: .public)")
                switch decision {
                case .open(let bundleID, _): byApp[bundleID, default: []].append(url)
                case .reveal: reveal.append(url)
                }
            }
            for (bundleID, files) in byApp {
                if await !open(files, with: bundleID) { reveal += files }
            }
            if !reveal.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(reveal) }
            let opened = byApp.map { "\($0.value.count) to \($0.key)" } + ["\(reveal.count) revealed"]
            log.info("batch \(batch): \(urls.count) received; \(opened.joined(separator: ", "), privacy: .public)")
            pending -= 1
            scheduleExit()
        }
    }

    /// Opens with a named app. Never "the default app": that is us.
    private func open(_ files: [URL], with bundleID: String) async -> Bool {
        guard let appURL = LaunchServicesControl.appURL(bundleID: bundleID) else {
            log.error("app not found: \(bundleID, privacy: .public)")
            return false
        }
        do {
            _ = try await NSWorkspace.shared.open(files, withApplicationAt: appURL, configuration: .init())
            return true
        } catch {
            // The error text can contain a file name, so it's private.
            log.error("open with \(bundleID, privacy: .public) failed: \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    private func scheduleExit() {
        exitTask?.cancel()
        exitTask = Task {
            try? await Task.sleep(for: Self.idleExit)
            guard !Task.isCancelled, pending == 0 else { return }
            log.info("idle, quitting after \(self.batchCount) batch(es)")
            NSApp.terminate(nil)
        }
    }

    /// nil when the settings file can't be read or has a mistake: files are then shown in Finder.
    private func loadConfig() -> RouterConfig? {
        do {
            return try ConfigStore().load()
        } catch {
            log.error("config unreadable, revealing files instead: \(String(describing: error), privacy: .private)")
            return nil
        }
    }

    /// Text or binary, and whether it's MPEG transport-stream video. Read in the background; gives
    /// up after `readTimeout` (then: unreadable, not video). A read that hangs past the limit no
    /// longer holds the helper: `Deadline` returns at the limit (review 2, M8).
    static func inspect(_ url: URL) async -> (ContentKind, Bool) {
        await Deadline.first(within: readTimeout, default: (ContentKind.unreadable, false)) {
            guard let head = FileHead.read(url) else { return (.unreadable, false) }
            return (Sniffer.classify(head), Sniffer.isMPEGTransportStream(head))
        }
    }

    /// The app that opened .ts before FileRouter took it over, from FileRouter's ownership record.
    /// nil if unknown or if it's the helper itself.
    nonisolated static func originalTSApp() -> String? {
        guard let key = TypeResolver.key(for: "ts"),
            let id = (try? OwnershipStore().load())?[key]?.original.first?.roleAll,
            !isHelper(id)
        else { return nil }
        return id
    }

    /// macOS's default app for movies (the default, not the first listed). nil if none, or if it's
    /// the helper itself.
    nonisolated static func systemMovieApp() -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(toOpen: .movie),
            let id = Bundle(url: url)?.bundleIdentifier, !isHelper(id)
        else { return nil }
        return id
    }

    nonisolated private static func isHelper(_ id: String) -> Bool {
        id.caseInsensitiveCompare(Identity.helperBundleID) == .orderedSame
    }

    /// The app macOS opens plain text with, never the helper itself. TextEdit if there is none.
    nonisolated static func systemTextEditor() -> String {
        guard let url = NSWorkspace.shared.urlForApplication(toOpen: .plainText),
            let id = Bundle(url: url)?.bundleIdentifier,
            id.caseInsensitiveCompare(Identity.helperBundleID) != .orderedSame
        else { return RouterConfig.fallbackEditor }
        return id
    }
}

/// A value computed the first time it's asked for, then reused.
private final class Lazy<T: Sendable>: Sendable {
    private let state: Mutex<T?>
    private let make: @Sendable () -> T

    init(_ make: @escaping @Sendable () -> T) {
        self.make = make
        state = Mutex(nil)
    }

    var value: T {
        if let cached = state.withLock({ $0 }) { return cached }
        let made = make()
        state.withLock { $0 = made }
        return made
    }
}
