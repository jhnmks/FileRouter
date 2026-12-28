import AppKit
import FileRouterPlatform

/// Finder actions: refreshing file icons and showing FileRouter's files.
extension AppModel {
    // MARK: Finder icons

    /// Finder caches file icons, so they can keep showing the previous app's icon after a change.
    /// Relaunching Finder redraws them. Only runs after the user confirms.
    func refreshFinderIcons() {
        let alert = NSAlert()
        alert.messageText = "Refresh File Icons?"
        alert.informativeText = "macOS keeps old file icons cached after the default app changes. FileRouter will restart your icon service and relaunch Finder. Your Finder windows close and reopen, and a copy in progress in Finder would be interrupted.\n\nPart of the cache belongs to the system and only clears when you log out or restart. If icons still look old, that's the reason; the files still open in the right app."
        alert.addButton(withTitle: "Relaunch Finder")
        alert.addButton(withTitle: "Cancel")
        alert.icon = NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        // The per-user icon agent first (launchd restarts it; the system copy is left alone),
        // then Finder, so Finder asks the fresh agent for icons.
        /// Returns killall's exit status (1 = no such process, which is fine for the icon agent).
        @discardableResult
        func killall(_ name: String) throws -> Int32 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            p.arguments = ["-u", NSUserName(), name]
            p.standardError = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus
        }
        Task {
            do {
                try killall("iconservicesagent")
                try await Task.sleep(for: .milliseconds(500))
                guard try killall("Finder") == 0 else { throw CocoaError(.executableLoad) }
            } catch {
                self.report("Couldn't relaunch Finder: \(error.localizedDescription)")
                return
            }
            // macOS restarts Finder by itself; make sure it's back in case it didn't.
            try? await Task.sleep(for: .seconds(2))
            if NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").isEmpty {
                let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
                _ = try? await NSWorkspace.shared.openApplication(at: finder, configuration: .init())
            }
        }
    }

    // MARK: Files

    func revealSettingsFile() {
        let file = engine.paths.configFile
        let isLink = (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
        if isLink || FileManager.default.fileExists(atPath: file.path) {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } else {
            report("There's no settings file yet. It's created the first time you apply changes.")
        }
    }

    func revealSnapshots() {
        let dir = engine.paths.snapshotsDirectory
        if FileManager.default.fileExists(atPath: dir.path) {
            NSWorkspace.shared.activateFileViewerSelecting([dir])
        } else {
            report("No snapshots yet. One is saved before every change.")
        }
    }
}
