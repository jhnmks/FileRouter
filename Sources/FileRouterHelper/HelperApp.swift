import AppKit
import FileRouterCore
import FileRouterPlatform
import os
import UniformTypeIdentifiers

/// Started by macOS when it has a file for us. Sends each file on, then quits.
/// No window, no Dock icon (LSUIElement), never runs in the background.
@main
@MainActor
final class HelperDelegate: NSObject, NSApplicationDelegate {
    /// Idle time before quitting. Quitting at once loses files opened right after (-600).
    static let idleExit: Duration = .milliseconds(800)

    /// Longest the helper waits to read a file's first bytes (a slow network disk) before giving
    /// the file to the editor anyway, which shows its own error if it really can't be read.
    static let readTimeout: Duration = .seconds(3)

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
        let router = Router(
            config: config ?? RouterConfig(), helperBundleID: Identity.helperBundleID,
            systemTextEditor: Self.systemTextEditor())
        let installed: (String) -> Bool = { LaunchServicesControl.appURL(bundleID: $0) != nil }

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
                    // .ts: video to the Video app, TypeScript (anything else) to the Source Code app.
                    decision = router.decideSmart(
                        route, isVideo: isVideo, systemVideoApp: Self.systemApp(for: "public.mpeg-2-transport-stream"),
                        systemTextApp: Self.systemTextEditor(), isInstalled: installed)
                } else {
                    decision = router.decide(kind, isInstalled: installed)
                }
                log.info("batch \(batch): \(url.lastPathComponent, privacy: .private) kind=\(kind.rawValue, privacy: .public) -> \(decision.description, privacy: .public)")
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
    /// up after `readTimeout` (then: unreadable, not video).
    static func inspect(_ url: URL) async -> (ContentKind, Bool) {
        await withTaskGroup(of: (ContentKind, Bool)?.self) { group in
            group.addTask {
                await Task.detached { () -> (ContentKind, Bool) in
                    guard let head = FileHead.read(url) else { return (.unreadable, false) }
                    return (Sniffer.classify(head), Sniffer.isMPEGTransportStream(head))
                }.value
            }
            group.addTask {
                try? await Task.sleep(for: readTimeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? (.unreadable, false)
        }
    }

    /// The first app macOS offers for a type, other than the helper. TextEdit if there is none.
    static func systemApp(for uti: String) -> String {
        guard let type = UTType(uti) else { return RouterConfig.fallbackEditor }
        for url in NSWorkspace.shared.urlsForApplications(toOpen: type) {
            if let id = Bundle(url: url)?.bundleIdentifier, id.caseInsensitiveCompare(Identity.helperBundleID) != .orderedSame {
                return id
            }
        }
        return RouterConfig.fallbackEditor
    }

    /// The app macOS opens plain text with, never the helper itself. TextEdit if there is none.
    static func systemTextEditor() -> String {
        guard let url = NSWorkspace.shared.urlForApplication(toOpen: .plainText),
            let id = Bundle(url: url)?.bundleIdentifier,
            id.caseInsensitiveCompare(Identity.helperBundleID) != .orderedSame
        else { return RouterConfig.fallbackEditor }
        return id
    }
}
