import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let services = ServiceProvider()

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Finder › right-click a file › Services › "Always Open This Kind With…" (roadmap task 5).
        NSApp.servicesProvider = services
        NSUpdateDynamicServices()
    }

    /// Quitting in the middle of an apply or undo would leave it unfinished.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = AppModel.current else { return .terminateNow }
        if !model.isBusy {
            // Another app asking FileRouter to quit (Homebrew before an uninstall or upgrade) isn't
            // kept waiting by a question nobody sees (review 2, C2).
            if model.isUninstalled || Self.isQuitFromAnotherApp { return .terminateNow }
            // Unapplied choices in the window would be lost (audit M15).
            return model.confirmDiscardingEdits("Quitting") ? .terminateNow : .terminateCancel
        }
        let alert = NSAlert()
        alert.messageText = "FileRouter Is Applying Changes"
        alert.informativeText = "Please wait a few seconds until it finishes, then quit."
        alert.addButton(withTitle: "OK")
        alert.runModal()
        return .terminateCancel
    }

    /// A plain "quit" Apple event from another app, like `osascript -e 'tell application id … to quit'`.
    /// Logging out or shutting down adds a reason, and those still ask about unapplied changes.
    private static var isQuitFromAnotherApp: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
            event.eventClass == kCoreEventClass, event.eventID == kAEQuitApplication
        else { return false }
        let quitReason = AEKeyword(0x7768_793F)  // keyAEQuitReason, 'why?'
        return event.attributeDescriptor(forKeyword: quitReason) == nil
            && event.paramDescriptor(forKeyword: quitReason) == nil
    }
}

/// Receives the Finder service. The selector name matches `NSMessage` in Info-App.plist.
@MainActor
final class ServiceProvider: NSObject {
    @objc func alwaysOpenWith(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        // Problems go back to Finder instead of a blocking alert inside the service call (review 2, L17).
        guard let model = AppModel.current else {
            error.pointee = "FileRouter isn't ready yet. Try again in a moment." as NSString
            return
        }
        if let message = model.quickChoose(urls) { error.pointee = message as NSString }
    }
}

@main
struct FileRouterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    // Not @State: in this SDK @State is a macro whose plugin ships only with Xcode.
    // The App value is created once, so a plain stored model is equivalent.
    private let model = AppModel()

    var body: some Scene {
        Window("FileRouter", id: "main") {
            MainView()
                .environment(model)
                .frame(minWidth: 820, minHeight: 560)
        }
        .defaultSize(width: 980, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appSettings) {
                Button("Uninstall FileRouter…") { model.beginUninstall() }
                    .disabled(!model.canAct)
            }
            CommandGroup(replacing: .help) {
                Button("FileRouter Guide") { model.showGuide() }
                    .keyboardShortcut("?", modifiers: .command)
                    .disabled(!model.canAct)
            }
            CommandGroup(after: .undoRedo) {
                Divider()
                Button("History…") { model.showHistory() }
                    .keyboardShortcut("y")
                    .disabled(!model.canAct)
                Button("Undo Last Apply…") { model.beginUndo() }
                    .keyboardShortcut("z", modifiers: [.command, .option])
                    .disabled(!model.canUndo || !model.canAct)
            }
            CommandMenu("Defaults") {
                Button("Review and Apply…") { model.beginApply() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.hasPendingWork || !model.canAct)
                Button("Discard Changes") { model.discard() }
                    .disabled(model.draft == model.saved || !model.canAct)
                Divider()
                Button("Refresh") { model.refresh() }
                    .keyboardShortcut("r")
                    .disabled(!model.canAct || model.isLoading)
                Divider()
                Button("Show Settings File in Finder") { model.revealSettingsFile() }
                Button("Show Snapshots in Finder") { model.revealSnapshots() }
                Divider()
                Button("Refresh File Icons…") { model.refreshFinderIcons() }
                    .disabled(!model.canAct)
            }
        }
    }
}
