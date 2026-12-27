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

        let router = Router(config: loadConfig(), helperBundleID: Identity.helperBundleID)
        let installed: (String) -> Bool = { LaunchServicesControl.appURL(bundleID: $0) != nil }

        var byApp: [String: [URL]] = [:]
        var reveal: [URL] = []
        for url in urls {
            guard url.isFileURL else {
                log.info("batch \(batch): ignored non-file URL (scheme \(url.scheme ?? "-", privacy: .public))")
                continue
            }
            let kind = FileHead.kind(of: url)
            let decision = router.decide(kind, isInstalled: installed)
            log.info("batch \(batch): \(url.lastPathComponent, privacy: .private) kind=\(kind.rawValue, privacy: .public) -> \(decision.description, privacy: .public)")
            switch decision {
            case .open(let bundleID, _): byApp[bundleID, default: []].append(url)
            case .reveal: reveal.append(url)
            }
        }

        Task {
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
            log.error("open with \(bundleID, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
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

    /// A broken config must not lose files: everything is revealed in Finder instead.
    private func loadConfig() -> RouterConfig {
        do {
            return try ConfigStore().load()
        } catch {
            log.error("config unreadable, revealing files instead: \(error.localizedDescription, privacy: .public)")
            return RouterConfig(editor: Identity.helperBundleID, binaryAction: .reveal)  // loop guard -> reveal
        }
    }
}
