import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Quitting in the middle of an apply or undo would leave it unfinished.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = AppModel.current else { return .terminateNow }
        if !model.isBusy {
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
            CommandGroup(replacing: .help) {
                Button("FileRouter Guide") { model.showGuide() }
                    .keyboardShortcut("?", modifiers: .command)
                    .disabled(model.isBusy)
            }
            CommandGroup(after: .undoRedo) {
                Divider()
                Button("Undo Last Apply…") { model.beginUndo() }
                    .keyboardShortcut("z", modifiers: [.command, .option])
                    .disabled(!model.canUndo || model.isBusy)
            }
            CommandMenu("Defaults") {
                Button("Review and Apply…") { model.beginApply() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.hasPendingWork || model.isBusy)
                Button("Discard Changes") { model.discard() }
                    .disabled(model.draft == model.saved || model.isBusy)
                Divider()
                Button("Refresh") { model.refresh() }
                    .keyboardShortcut("r")
                    .disabled(model.isBusy || model.isLoading)
                Divider()
                Button("Show Settings File in Finder") { model.revealSettingsFile() }
                Button("Show Snapshots in Finder") { model.revealSnapshots() }
                Divider()
                Button("Refresh File Icons…") { model.refreshFinderIcons() }
                    .disabled(model.isBusy)
            }
        }
    }
}
