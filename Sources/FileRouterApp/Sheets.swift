import FileRouterCore
import FileRouterPlatform
import SwiftUI

/// One sheet for review -> working -> result, and for undo, so nothing flickers between steps.
struct ChangesSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch model.stage {
            case .review: ReviewView()
            case .working: WorkingView()
            case .applied(let report): AppliedView(report: report)
            case .undoReview(let preview): UndoReviewView(preview: preview)
            case .undone(let report): UndoneView(report: report)
            case .failed(let message): FailedView(message: message)
            }
        }
        .frame(minWidth: 860, idealWidth: 960, maxWidth: 1200)
        .frame(minHeight: 620, idealHeight: 760, maxHeight: .infinity)
        .interactiveDismissDisabled(isWorking)
    }

    private var isWorking: Bool {
        if case .working = model.stage { return true }
        return false
    }
}

private struct SheetButtons<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)  // keeps the buttons at the bottom when the content is short
            Divider()
            HStack(spacing: 10) {
                Spacer()
                content
            }
            .padding(16)
        }
    }
}

// MARK: Review

private struct ReviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let switching = model.switchingChanges
        let lockIns = model.lockInChanges
        let count = model.changes.count
        let settings = model.settingChanges
        let subtitle: String = {
            var parts: [String] = []
            if !switching.isEmpty {
                parts.append("\(switching.count) file type\(switching.count == 1 ? "" : "s") will open in a different app.")
            }
            if !lockIns.isEmpty {
                parts.append("\(lockIns.count) already open\(lockIns.count == 1 ? "s" : "") in the app you chose and will be locked in.")
            }
            return parts.isEmpty
                ? "Your choices change, but no file opens in a different app. Applying saves them."
                : parts.joined(separator: " ")
        }()
        VStack(spacing: 0) {
            SheetHeader(
                symbol: "list.bullet.rectangle.portrait", tint: .accentColor, title: "Review Changes",
                subtitle: subtitle)
            Divider()
            List {
                if !switching.isEmpty {
                    Section("Will open in a different app") {
                        ForEach(switching) { row in ChangeRowView(row: row) }
                    }
                }
                if !lockIns.isEmpty {
                    Section("Already open in the app you chose · will be locked in") {
                        ForEach(lockIns) { row in ChangeRowView(row: row) }
                    }
                }
                if !settings.isEmpty {
                    Section("Your choices") {
                        ForEach(settings) { s in
                            HStack(spacing: 10) {
                                Image(systemName: s.symbol)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28)
                                Text(s.title).font(.body.monospaced())
                                Spacer()
                                Text(s.detail).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
                if count == 0 && settings.isEmpty {
                    Text("Nothing to change.").foregroundStyle(.secondary)
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 380, maxHeight: .infinity)
            .layoutPriority(1)  // the list fills the sheet before the bottom spacer gets any room
            if !lockIns.isEmpty {
                NoteRow(
                    symbol: "lock.fill", tint: .secondary,
                    text: "Locking in saves your choice, so installing another app (for example Keynote or Xcode) can't quietly take these files over.")
            }
            ForEach(model.quietChoiceNotes, id: \.self) { note in
                NoteRow(symbol: "info.circle", tint: .secondary, text: note)
            }
            if model.changes.contains(where: \.viaHelper) {
                NoteRow(
                    symbol: "arrow.triangle.branch", tint: .teal,
                    text: "Files without an extension go through FileRouter Helper, which sends text files to \(model.name(for: model.draft.helperEditor)).")
            }
            if model.changes.contains(where: { !$0.warnings.isEmpty }) {
                NoteRow(
                    symbol: "exclamationmark.triangle.fill", tint: .orange,
                    text: "Some of these extensions are shared with other kinds of files. See the notes above.")
            }
            NoteRow(
                symbol: "lock.shield", tint: .secondary,
                text: "A snapshot is saved first. You can undo this from the toolbar at any time.")
            SheetButtons {
                Button("Cancel") { model.closeFlow() }
                    .keyboardShortcut(.cancelAction)
                Button("Apply") { model.confirmApply() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct ChangeRowView: View {
    @Environment(AppModel.self) private var model
    let row: ChangeRow

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: model.icons.file(uti: row.uti, ext: row.ext))
                .resizable()
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.label).font(.body.monospaced()).lineLimit(2)
                if row.isRelease {
                    Text("No longer managed. Goes back to how it was before FileRouter.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(row.warnings, id: \.self) { w in
                    Label(w, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 8)
            if row.isLockIn {
                Image(systemName: "lock.fill").foregroundStyle(.secondary).help("Already opens here; this saves it")
                AppBadge(bundleID: row.to)
                    .font(.callout.weight(.medium))
            } else {
                AppBadge(bundleID: row.from, placeholder: "No App")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                AppBadge(bundleID: row.to)
                    .font(.callout.weight(.medium))
            }
        }
        .padding(.vertical, 3)
    }
}

private struct NoteRow: View {
    let symbol: String
    let tint: Color
    let text: String

    var body: some View {
        Label {
            Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }
}

// MARK: Working

private struct WorkingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large)
            Text(model.progress).font(.headline)
            Text("This usually takes a few seconds. Please don't quit FileRouter.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 420)
        .padding()
    }
}

// MARK: Results

private struct AppliedView: View {
    @Environment(AppModel.self) private var model
    let report: ApplyReport

    var body: some View {
        let failures = report.failures
        let fixable = failures.filter { $0.key != Desired.noExtensionKey }
        VStack(spacing: 0) {
            if report.changes.isEmpty {
                SheetHeader(symbol: "checkmark.circle.fill", tint: .green, title: "Settings Saved",
                    subtitle: "No file types needed to change.")
            } else if failures.isEmpty {
                SheetHeader(symbol: "checkmark.circle.fill", tint: .green, title: "Changes Applied",
                    subtitle: "Every file type now opens with the app you chose.")
            } else {
                SheetHeader(symbol: "exclamationmark.triangle.fill", tint: .orange, title: "Some Changes Didn't Take Effect",
                    subtitle: "\(failures.count) of \(report.verifications.count) still open in another app.")
            }
            if !report.verifications.isEmpty {
                Divider()
                List(report.verifications) { v in
                    HStack(spacing: 10) {
                        Image(systemName: v.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(v.ok ? .green : .red)
                        Text(v.ext.isEmpty ? "Files without extension" : "." + v.ext).font(.body.monospaced())
                            .help(v.key.description)
                        Spacer()
                        if v.ok {
                            AppBadge(bundleID: v.key == Desired.noExtensionKey ? model.draft.helperEditor : v.expected)
                        } else {
                            Text("still").foregroundStyle(.secondary)
                            AppBadge(bundleID: v.actual, placeholder: "No App")
                        }
                    }
                }
                .listStyle(.inset)
                .frame(minHeight: 380, maxHeight: .infinity)
                .layoutPriority(1)  // the list fills the sheet before the bottom spacer gets any room
            }
            if !fixable.isEmpty {
                NoteRow(symbol: "questionmark.circle", tint: .accentColor,
                    text: "macOS can set these itself, but it will ask you to confirm each one.")
            }
            if !report.changes.isEmpty {
                NoteRow(symbol: "photo.on.rectangle", tint: .secondary,
                    text: "Finder may keep showing old file icons until you log out or restart. The files still open in the right app.")
            }
            SheetButtons {
                if !report.changes.isEmpty {
                    Button("Refresh Finder Icons…") { model.refreshFinderIcons() }
                }
                if !fixable.isEmpty {
                    Button("Ask macOS…") { model.askMacOS(fixable) }
                }
                Button("Done") { model.closeFlow() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct FailedView: View {
    @Environment(AppModel.self) private var model
    let message: String

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(symbol: "xmark.octagon.fill", tint: .red, title: "Couldn't Finish",
                subtitle: "Your previous settings are saved in a snapshot.")
            Text(message)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            SheetButtons {
                Button("Show Snapshots") { model.revealSnapshots() }
                Button("Close") { model.closeFlow() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

// MARK: Undo

private struct UndoReviewView: View {
    @Environment(AppModel.self) private var model
    let preview: UndoPreview

    var body: some View {
        let plan = preview.plan
        VStack(spacing: 0) {
            SheetHeader(
                symbol: "arrow.uturn.backward.circle.fill", tint: .accentColor, title: "Undo Last Apply",
                subtitle: "Puts back what FileRouter changed on \(preview.record.date.formatted(date: .abbreviated, time: .shortened)).")
            Divider()
            List {
                if !plan.changes.isEmpty {
                    Section("Will be put back") {
                        ForEach(plan.changes, id: \.key) { c in
                            UndoRow(key: c.key, from: c.before.first?.roleAll, to: c.after.first?.roleAll)
                        }
                    }
                }
                if !plan.conflicts.isEmpty {
                    Section("Changed by another app since — left as is") {
                        ForEach(plan.conflicts, id: \.key) { c in
                            HStack {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                Text(TypeResolver.label(for: c.key)).font(.body.monospaced())
                                Spacer()
                                AppBadge(bundleID: c.found.first?.roleAll)
                            }
                        }
                    }
                }
                if plan.changes.isEmpty && plan.conflicts.isEmpty {
                    Text("Nothing in your file types needs to change. Your settings file goes back to how it was.")
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 380, maxHeight: .infinity)
                .layoutPriority(1)  // the list fills the sheet before the bottom spacer gets any room
            SheetButtons {
                Button("Cancel") { model.closeFlow() }
                    .keyboardShortcut(.cancelAction)
                Button("Undo") { model.confirmUndo() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct UndoRow: View {
    let key: HandlerKey
    let from: String?
    let to: String?

    var body: some View {
        HStack(spacing: 10) {
            Text(key == Desired.noExtensionKey ? "Files without extension" : TypeResolver.label(for: key))
                .font(.body.monospaced())
            Spacer()
            AppBadge(bundleID: from).foregroundStyle(.secondary)
            Image(systemName: "arrow.right").foregroundStyle(.tertiary)
            AppBadge(bundleID: to)
        }
    }
}

private struct UndoneView: View {
    @Environment(AppModel.self) private var model
    let report: UndoReport

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                symbol: "checkmark.circle.fill", tint: .green, title: "Undone",
                subtitle: report.conflicts.isEmpty
                    ? "Everything FileRouter changed is back to how it was."
                    : "\(report.reverted.count) put back. \(report.conflicts.count) left as is because another app changed them.")
            SheetButtons {
                Button("Done") { model.closeFlow() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

// MARK: Add extension

struct AddExtensionSheet: View {
    @Environment(AppModel.self) private var model
    let groupID: String
    // State declared without the @State macro (its plugin ships only with Xcode).
    private let textState = State(initialValue: "")
    private var text: String { textState.wrappedValue }
    @FocusState private var focused: Bool

    var body: some View {
        let group = Catalog.group(groupID)
        let check = Catalog.check(text, config: model.draft)
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                IconTile(symbol: group?.symbol ?? "doc", tint: group?.tint ?? .accentColor, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Add Extension to \(group?.title ?? "Group")").font(.title3.weight(.semibold))
                    Text("Files with this extension will follow the group's app.").foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)

            VStack(alignment: .leading, spacing: 10) {
                TextField("Extension, for example odin", text: textState.projectedValue)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .focused($focused)
                    .onSubmit(add)
                status(check)
                    .font(.callout)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)

            SheetButtons {
                Button("Cancel") { model.closeFlow() }
                    .keyboardShortcut(.cancelAction)
                Button("Add", action: add)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!isOK(check))
            }
        }
        .frame(width: 460)
        .onAppear { focused = true }
    }

    private func isOK(_ check: Catalog.ExtensionCheck) -> Bool {
        if case .ok = check { return true }
        return false
    }

    private func add() {
        guard case .ok(let ext) = Catalog.check(text, config: model.draft) else { return }
        model.closeFlow()
        model.addExtension(ext, to: groupID)
    }

    @ViewBuilder
    private func status(_ check: Catalog.ExtensionCheck) -> some View {
        switch check {
        case .empty:
            Text("Type the part after the dot.").foregroundStyle(.secondary)
        case .invalid:
            Label("Use letters, numbers, - or _ only.", systemImage: "xmark.circle.fill").foregroundStyle(.red)
        case .forbidden(let reason):
            Label(reason, systemImage: "hand.raised.fill").foregroundStyle(.red)
        case .alreadyListed(let title):
            Label("Already in \(title).", systemImage: "info.circle.fill").foregroundStyle(.secondary)
        case .ok(let ext):
            VStack(alignment: .leading, spacing: 4) {
                if let r = TypeResolver.resolve(ext) {
                    if r.isDynamic {
                        Label("No app declares .\(ext). FileRouter will set it by extension.", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Label("macOS knows this as \(r.uti).", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                    if !r.otherTypes.isEmpty || Catalog.warnings[ext] != nil {
                        Label(
                            Catalog.warnings[ext] ?? "Also used by: \(r.otherTypes.joined(separator: ", ")). Those files will change too.",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .foregroundStyle(.orange)
                    }
                }
            }
        }
    }
}
