import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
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
            }
            CommandGroup(after: .undoRedo) {
                Divider()
                Button("Undo Last Apply…") { model.beginUndo() }
                    .keyboardShortcut("z", modifiers: [.command, .option])
                    .disabled(!model.canUndo)
            }
            CommandMenu("Defaults") {
                Button("Review and Apply…") { model.beginApply() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.hasPendingWork)
                Button("Discard Changes") { model.discard() }
                    .disabled(!model.hasPendingWork)
                Divider()
                Button("Refresh") { model.refresh() }
                    .keyboardShortcut("r")
                Divider()
                Button("Show Settings File in Finder") { model.revealSettingsFile() }
                Button("Show Snapshots in Finder") { model.revealSnapshots() }
                Divider()
                Button("Refresh Finder Icons…") { model.refreshFinderIcons() }
            }
        }
    }
}
