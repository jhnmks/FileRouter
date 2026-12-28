import AppKit
import FileRouterCore
import FileRouterPlatform
import os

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
                let kind = await Self.kind(of: url)
                // A broken settings file must not lose or misroute files: show them in Finder.
                let decision = config == nil ? .reveal(reason: .brokenConfig) : router.decide(kind, isInstalled: installed)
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

    /// Text or binary, read in the background. Gives up after `readTimeout`.
    static func kind(of url: URL) async -> ContentKind {
        await withTaskGroup(of: ContentKind?.self) { group in
            group.addTask { await Task.detached { FileHead.kind(of: url) }.value }
            group.addTask {
                try? await Task.sleep(for: readTimeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? .unreadable
        }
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
