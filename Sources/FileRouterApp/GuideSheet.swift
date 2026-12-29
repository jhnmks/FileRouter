import AppKit
import SwiftUI

/// The user guide: what FileRouter is, how to use it, and what the symbols mean.
struct GuideSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    intro
                    GuideSection(title: "How to Use It", symbol: "hand.point.up.left") {
                        Step(number: 1, title: "Pick a category", text: "Choose a kind of file in the sidebar, for example Source Code or PDF.")
                        Step(number: 2, title: "Choose an app", text: "Use the Open with menu. Every extension in the category follows it.")
                        Step(number: 3, title: "Fine-tune if you like", text: "Give a single extension its own app, set it to Not Set to leave it to macOS, or add an extension that's missing.")
                        Step(number: 4, title: "Review and apply", text: "Nothing changes until you click Review and Apply. You'll see every change, old app and new app, before it happens.")
                    }
                    GuideSection(title: "What the Symbols Mean", symbol: "info.bubble") {
                        Legend(icon: "checkmark.circle.fill", tint: .green, title: "Opens in your chosen app", text: "Everything is as you set it.")
                        Legend(icon: "circle.fill", tint: .accentColor, title: "Changed, not applied yet", text: "Click Review and Apply to make it take effect.")
                        Legend(icon: "exclamationmark.triangle.fill", tint: .orange, title: "Doesn't open in your chosen app", text: "Another app took it over, often after an install or update. The category shows a Fix button.")
                        Legend(icon: "lock.fill", tint: .secondary, title: "View only", text: "Disk images and installers. FileRouter shows what opens them but never changes them.")
                        Legend(icon: "circle.slash", tint: .secondary, title: "No App", text: "Nothing on your Mac opens these files yet.")
                    }
                    GuideSection(title: "Files Without an Extension", symbol: "doc.badge.ellipsis") {
                        Paragraph("Files like LICENSE, Makefile or .zshrc have no extension. macOS won't let you pick an app for them the normal way.")
                        Paragraph("FileRouter includes a tiny helper for this. When you open such a file, the helper checks whether it's text, sends text to the app you chose, and shows anything else in Finder. Then it quits. It never runs in the background.")
                    }
                    GuideSection(title: "Safe by Design", symbol: "lock.shield") {
                        Legend(icon: "camera.on.rectangle", tint: .accentColor, title: "A snapshot before every change", text: "Your previous settings are always saved first.")
                        Legend(icon: "arrow.uturn.backward.circle", tint: .accentColor, title: "Undo anytime", text: "Undo reverses only what FileRouter changed. If another app changed something since, FileRouter leaves it alone.")
                        Legend(icon: "hand.raised", tint: .accentColor, title: "Some things are never touched", text: "Your web browser, web pages, apps and installers.")
                        Legend(icon: "moon.zzz", tint: .accentColor, title: "Nothing in the background", text: "No login items, no data collection, no network access.")
                    }
                    GuideSection(title: "More Ways to Use It", symbol: "sparkles") {
                        Legend(icon: "cursorarrow.click.2", tint: .accentColor, title: "From Finder", text: "Right-click a file › Services › Always Open This Kind With…. This window opens with a small sheet where you pick the app and review just that change.")
                        Legend(icon: "clock.arrow.circlepath", tint: .accentColor, title: "History", text: "The last 50 changes FileRouter finished and the last 20 snapshots. Undo Back to Here reverses a change and everything newer in one go.")
                        Legend(icon: "chevron.left.forwardslash.chevron.right", tint: .accentColor, title: ".ts files", text: "TypeScript and video share .ts. Once Source Code has an app and .ts follows that category, FileRouter checks each file: video opens in your Video app, TypeScript in your Source Code app.")
                        Legend(icon: "trash", tint: .accentColor, title: "Uninstall", text: "More › Uninstall FileRouter… puts the file types FileRouter manages back to how they were, then removes the app. Types another app changed since are left alone. Don't just drag it to the Trash. Installed with Homebrew? See below.")
                    }
                    GuideSection(title: "Homebrew", symbol: "mug") {
                        Paragraph("You can install and update FileRouter with Homebrew. Homebrew replaces or deletes the app, so FileRouter first puts your file types back. That way no file is ever left pointing at an app that's gone.")
                        Legend(icon: "arrow.down.circle", tint: .accentColor, title: "Install", text: "Run this in Terminal:")
                        Command("brew install --cask jhnmks/tap/filerouter")
                        Paragraph("FileRouter isn't notarized yet. The first time you open it, macOS blocks it: click Done, then open System Settings › Privacy & Security and click Open Anyway.")
                        Legend(icon: "arrow.triangle.2.circlepath", tint: .accentColor, title: "Update", text: "Homebrew updates FileRouter like any other app:")
                        Command("brew upgrade --cask filerouter")
                        Paragraph("Before the old copy goes, your file types go back to how they were before FileRouter. Your choices are kept. Open FileRouter afterwards: a bar says it was updated. Click Review and Apply to set your file types again. macOS may ask you to click Open Anyway once more.")
                        Legend(icon: "trash", tint: .accentColor, title: "Uninstall", text: "Use Homebrew, not the Trash:")
                        Command("brew uninstall --cask filerouter")
                        Paragraph("Your file types go back first, then the app is removed. Types another app changed since are left alone. Your choices stay in ~/.config/filerouter, so reinstalling shows them again.")
                        Paragraph("To also delete your choices, FileRouter's history and its preferences:")
                        Command("brew uninstall --zap --cask filerouter")
                        Legend(icon: "hand.raised", tint: .orange, title: "If Homebrew stops", text: "If a file type would still open with FileRouter Helper, Homebrew stops and FileRouter stays installed, so nothing breaks. The message says why. Open FileRouter, finish or undo what it shows, then run the command again.")
                        Legend(icon: "square.and.arrow.up.on.square", tint: .secondary, title: "Uninstalled from the app instead?", text: "If you used More › Uninstall FileRouter…, Homebrew still thinks FileRouter is installed. Run brew uninstall --cask filerouter afterwards to tidy that up. It's safe: there's nothing left to put back.")
                        Legend(icon: "xmark.octagon", tint: .secondary, title: "No need to quit first", text: "Homebrew asks FileRouter to quit by itself. If FileRouter is in the middle of applying a change, that change finishes first.")
                    }
                    GuideSection(title: "Good to Know", symbol: "lightbulb") {
                        Legend(icon: "photo.on.rectangle", tint: .secondary, title: "Finder icons can lag behind", text: "Files open in the new app right away, but Finder may keep old icons until you log out. Try More > Refresh File Icons.")
                        Legend(icon: "exclamationmark.triangle", tint: .secondary, title: "Shared extensions", text: "Some extensions mean two things, like .key (Keynote and private keys). FileRouter warns you on those rows.")
                        Legend(icon: "doc.text", tint: .secondary, title: "Your settings file", text: "Your choices are saved in ~/.config/filerouter/config.json, so you can keep them with your dotfiles.")
                    }
                }
                .padding(28)
            }
            Divider()
            HStack {
                Button("Show Settings File") { model.revealSettingsFile() }
                Spacer()
                Button("Get Started") { model.closeFlow() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .padding(16)
        }
        .frame(minWidth: 680, idealWidth: 720, minHeight: 620, idealHeight: 760)
    }

    private var intro: some View {
        HStack(alignment: .top, spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 6) {
                Text("Welcome to FileRouter").font(.largeTitle.weight(.semibold))
                Text("FileRouter decides which app opens each kind of file on your Mac. Send code to your editor, PDFs to your favourite reader and videos to your player, all from one window, including files without an extension.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct GuideSection<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: symbol)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.primary)
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

private struct Step: View {
    let number: Int
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.callout.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Color.accentColor, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct Legend: View {
    let icon: String
    let tint: Color
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A Terminal command, selectable so it can be copied.
private struct Command: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.callout.monospaced())
            .textSelection(.enabled)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.leading, 36)
    }
}

private struct Paragraph: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
