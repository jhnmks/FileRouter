import AppKit
import FileRouterCore
import FileRouterPlatform
import SwiftUI

/// Finder › Services › "Always Open This Kind With…": pick the app for this file's kind, then review.
/// The file travels with the sheet, and the sheet is rebuilt for each file, so a second request
/// never shows the app picked for the first one (review 2, M5).
struct QuickChooseSheet: View {
    @Environment(AppModel.self) private var model
    let target: QuickTarget
    private let appState: State<String?>
    private let groupState = State<String>(initialValue: "code")
    private let scopeState: State<FinderChoice.Scope>

    init(target: QuickTarget) {
        self.target = target
        appState = State(initialValue: nil)
        scopeState = State(initialValue: target.defaultScope)
    }

    private var scope: FinderChoice.Scope { scopeState.wrappedValue }

    var body: some View {
        let kind = target.ext.isEmpty ? "files without an extension" : ".\(target.ext) files"
        let options = optionsWithPicked
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: target.url.path))
                    .resizable().frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Always Open \(kind.prefix(1).uppercased() + kind.dropFirst()) With…").font(.title3.weight(.semibold))
                    Text(target.url.lastPathComponent).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    if let current = target.current {
                        HStack(spacing: 4) {
                            Text("Opens in").foregroundStyle(.secondary)
                            AppBadge(bundleID: model.realApp(current, ext: target.ext))
                        }
                        .font(.caption)
                    }
                }
                Spacer()
            }
            .padding(20)

            if !target.otherKinds.isEmpty {
                note(
                    "You selected other kinds of files too (\(target.otherKinds.map { $0.isEmpty ? "no extension" : "." + $0 }.joined(separator: " "))). Only \(kind) are set here; use the service again for the others.",
                    symbol: "info.circle", tint: .secondary)
            }

            if let refusal = target.refusal {
                Label(refusal, systemImage: "hand.raised.fill")
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Form {
                    if target.isSmart {
                        // Owner decision D3: say which .ts files this is for.
                        Picker("Set the app for", selection: scopeState.projectedValue) {
                            Text("TypeScript files").tag(FinderChoice.Scope.typescript)
                            Text("Video files").tag(FinderChoice.Scope.video)
                            Text("Every .\(target.ext) file, video included").tag(FinderChoice.Scope.everyFile)
                        }
                        .onChange(of: scope) { appState.wrappedValue = nil }
                    }
                    Picker("Open with", selection: appSelection) {
                        Text("Choose an App").tag(String?.none)
                        Divider()
                        ForEach(options) { app in
                            Label { Text(app.name) } icon: { Image(nsImage: model.icons.menuIcon(app)) }
                                .tag(Optional(app.bundleID))
                        }
                        Divider()
                        // Review 2, L18: any app, as in the main window.
                        Text("Other…").tag(Optional(Self.otherTag))
                    }
                    if !target.isSmart {
                        if let groupID = target.groupID, let group = Catalog.group(groupID) {
                            LabeledContent("Category", value: group.title)
                        } else {
                            Picker("Add to category", selection: groupState.projectedValue) {
                                ForEach(Catalog.groups.filter { !$0.isReadOnly && !$0.isNoExtension }) { g in
                                    Text(g.title).tag(g.id)
                                }
                            }
                        }
                    }
                }
                .formStyle(.grouped)
                ForEach(notes, id: \.text) { n in note(n.text, symbol: n.symbol, tint: n.tint) }
            }

            Spacer(minLength: 12)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { model.closeFlow() }
                    .keyboardShortcut(.cancelAction)
                if target.refusal == nil {
                    Button("Review and Apply…") {
                        guard let app = appState.wrappedValue else { return }
                        model.confirmQuickChoose(
                            target, app: app, scope: scope, addTo: target.groupID == nil ? groupState.wrappedValue : nil)
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(appState.wrappedValue == nil || videoNeedsSourceCode)
                }
            }
            .padding(16)
        }
        .frame(width: 560)
        .frame(minHeight: 340)
    }

    private static let otherTag = "\u{0}other"

    /// "Other…" opens the app picker instead of being selected.
    private var appSelection: Binding<String?> {
        Binding(
            get: { appState.wrappedValue },
            set: { value in
                guard value == Self.otherTag else { return appState.wrappedValue = value }
                model.pickOtherApp { id in appState.wrappedValue = id }
            })
    }

    /// The apps for this scope, plus one picked with Other….
    private var optionsWithPicked: [AppRef] {
        var list = target.apps[scope] ?? []
        if let picked = appState.wrappedValue, !list.contains(where: { $0.id == picked.lowercased() }),
            let ref = model.app(for: picked)
        {
            list.insert(ref, at: 0)
        }
        return list
    }

    /// Video .ts files only reach the Video app while .ts is checked per file, which needs a
    /// Source Code app.
    private var videoNeedsSourceCode: Bool { scope == .video && !target.isRouted }

    private struct Note { let text: String; let symbol: String; let tint: Color }

    /// What this choice really does, for this scope (review 2, M6).
    private var notes: [Note] {
        var out: [Note] = []
        let ext = target.ext
        switch scope {
        case .typescript:
            let n = Catalog.group("code").map { model.saved.extensions(of: $0).count } ?? 0
            out.append(Note(
                text: "This is the app for all Source Code files (\(n) extensions). FileRouter Helper checks each .\(ext) file: TypeScript opens here, video in \(videoApp).",
                symbol: "arrow.triangle.branch", tint: .teal))
        case .video:
            if videoNeedsSourceCode {
                out.append(Note(
                    text: "Video .\(ext) files only go to your Video app when Source Code has an app, so FileRouter Helper checks each file. Choose TypeScript files first, or Every .\(ext) file.",
                    symbol: "exclamationmark.triangle.fill", tint: .orange))
            } else {
                out.append(Note(
                    text: "This is the app for all Video files. Video .\(ext) files open here, TypeScript in \(model.name(for: model.saved.groups["code"])).",
                    symbol: "arrow.triangle.branch", tint: .teal))
            }
        case .everyFile:
            out.append(Note(
                text: "Every .\(ext) file opens in this app, TypeScript and video alike. FileRouter Helper no longer checks them.",
                symbol: "exclamationmark.triangle.fill", tint: .orange))
        case .kind:
            if let w = Catalog.warnings[ext] {
                out.append(Note(text: w, symbol: "exclamationmark.triangle.fill", tint: .orange))
            }
        }
        if scope == .kind || scope == .everyFile, !ext.isEmpty {
            let siblings = Linking.siblings(of: ext, in: model.saved, keyFor: TypeResolver.key(for:))
            if !siblings.isEmpty {
                out.append(Note(
                    text: "Also changes \(siblings.map { "." + $0 }.joined(separator: " ")): macOS treats them as the same kind.",
                    symbol: "link", tint: .secondary))
            }
        }
        return out
    }

    private var videoApp: String { model.saved.groups["video"].map { model.name(for: $0) } ?? "macOS's video app" }

    private func note(_ text: String, symbol: String, tint: Color) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.vertical, 2)
    }
}
