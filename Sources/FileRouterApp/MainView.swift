import AppKit
import FileRouterCore
import FileRouterPlatform
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        // The sidebar always stays visible: no toggle button, and collapsing is ignored.
        NavigationSplitView(columnVisibility: .constant(.all)) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 230, ideal: 260, max: 340)
                .toolbar(removing: .sidebarToggle)
                // Declared on the sidebar column, so it sits in the sidebar's part of the toolbar,
                // in the spot the sidebar toggle used to occupy.
                .toolbar {
                    // Flexible space pushes the button to the sidebar's right edge, like the toggle.
                    ToolbarSpacer(.flexible)
                    ToolbarItem(placement: .automatic) {
                        Button {
                            model.showGuide()
                        } label: {
                            Label("How FileRouter Works", systemImage: "info.circle")
                        }
                        .help("What FileRouter does and how to use it")
                    }
                }
        } detail: {
            Group {
                if let item = model.selectedGroup {
                    CategoryDetail(item: item)
                        .id(item.id)
                } else {
                    ContentUnavailableView(
                        "Choose a Category", systemImage: "sidebar.left",
                        description: Text("Pick a kind of file on the left to choose the app that opens it."))
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if let notice = model.helperNotice { HelperNoticeBar(notice: notice) }
                    if model.clearedChoices != nil { ClearedChoicesBar() }
                    if model.choicesWaitAfterUpdate { UpdatedBar() }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if model.hasPendingWork { PendingBar() }
            }
            .animation(.snappy(duration: 0.2), value: model.hasPendingWork)
        }
        .searchable(text: $model.search, placement: .sidebar, prompt: "Search extensions")
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.reloadConfigFromDisk()
        }
        .toolbar { Toolbar() }
        .overlay {
            if model.isLoading && model.actual.isEmpty {
                ProgressView("Reading your settings…")
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .sheet(item: $model.flow, onDismiss: { model.sheetDismissed() }) { flow in
            switch flow {
            case .changes: ChangesSheet()
            case .addExtension(let groupID): AddExtensionSheet(groupID: groupID)
            case .guide: GuideSheet()
            case .history: HistorySheet()
            case .quickChoose(let target): QuickChooseSheet(target: target).id(target.id)
            }
        }
        .alert(
            "FileRouter", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })
        ) {
            Button("OK") { model.alert = nil }
        } message: {
            Text(model.alert ?? "")
        }
    }
}

// MARK: Sidebar

private struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        // The footer sits below the list (not in a safe-area inset), so rows can't scroll under it.
        VStack(spacing: 0) {
            List(selection: $model.selection) {
                ForEach(model.visibleSections, id: \.section) { entry in
                    Section(entry.section.rawValue) {
                        ForEach(entry.groups) { item in
                            SidebarRow(item: item).tag(item.id)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if model.visibleGroups.isEmpty {
                    ContentUnavailableView.search(text: model.search)
                }
            }
            SidebarFooter()
        }
    }
}

private struct SidebarRow: View {
    @Environment(AppModel.self) private var model
    let item: GroupItem

    var body: some View {
        let health = model.health(item)
        HStack(spacing: 10) {
            IconTile(symbol: item.group.symbol, tint: item.group.tint, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.group.title).lineLimit(1)
                Text(model.sidebarSubtitle(item))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            let attention = health.drift.count + health.missing.count
            if attention > 0 {
                Text("\(attention)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.orange, in: Capsule())
                    .help("\(attention) need attention")
                    .accessibilityLabel("\(attention) extension\(attention == 1 ? "" : "s") need\(attention == 1 ? "s" : "") attention")
            } else if !health.pending.isEmpty || !health.releasing.isEmpty {
                Circle()
                    .fill(.tint)
                    .frame(width: 7, height: 7)
                    .help("Changed, not applied yet")
                    .accessibilityLabel("Changed, not applied yet")
            } else if item.group.isReadOnly {
                Image(systemName: "lock.fill")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel("View only")
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

private struct SidebarFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            Label {
                Text("Snapshot before every change. Undo anytime.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "lock.shield").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(.background.secondary)
    }
}

// MARK: Detail

private struct CategoryDetail: View {
    @Environment(AppModel.self) private var model
    let item: GroupItem

    var body: some View {
        let health = model.health(item)
        Form {
            Section {
                CategoryHeader(item: item)
            }

            if let problem = model.configProblem {
                ConfigProblemBanner(problem: problem)
            } else if !model.configIssues.isEmpty {
                Section {
                    ForEach(model.configIssues, id: \.self) { issue in
                        Label(issue, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Ignored in your settings file")
                }
            }

            if !health.missing.isEmpty {
                MissingAppBanner(item: item, extensions: health.missing)
            }
            if !health.drift.isEmpty {
                DriftBanner(item: item, extensions: health.drift)
            }

            Section {
                OpenWithRow(item: item)
                    .disabled(model.configProblem != nil)
                if !model.actual.isEmpty {
                    LabeledContent("Opens now") {
                        UsageBadges(item: item)
                            .frame(maxWidth: 360, alignment: .trailing)
                    }
                }
            } footer: {
                if !health.pending.isEmpty || !health.releasing.isEmpty {
                    Label("Changed. Click Review and Apply to make it take effect.", systemImage: "circle.fill")
                        .font(.caption)
                        .foregroundStyle(.tint)
                }
            }

            if item.group.isNoExtension {
                Section("How It Works") { NoExtensionDetails() }
            } else {
                Section {
                    if item.group.isReadOnly { ReadOnlyNote() }
                    ForEach(model.visibleFormats(item)) { format in
                        FormatRow(format: format, group: item.group)
                    }
                    if !item.group.isReadOnly {
                        AddExtensionButton(groupID: item.group.id)
                    }
                } header: {
                    Text("Extensions")
                } footer: {
                    if !item.group.isReadOnly {
                        Text("Give one extension its own app with the menu on its row.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let error = model.planError {
                Section {
                    Label(error, systemImage: "exclamationmark.octagon.fill").foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(item.group.title)
        .navigationSubtitle(item.group.section.rawValue)
    }
}

/// The settings file can't be read or has a mistake. FileRouter never replaces it with defaults.
private struct ConfigProblemBanner: View {
    @Environment(AppModel.self) private var model
    let problem: String

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.octagon.fill")
                    .font(.title2)
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your settings file needs attention").font(.headline)
                    Text(problem).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    Text("Nothing can be applied until it's fixed. Your file types are unchanged.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Show File") { model.revealSettingsFile() }
                        Button("Try Again") { model.retryConfig() }
                        Button("Start Over…") { model.startOverConfig() }
                    }
                    .padding(.top, 4)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        }
    }
}

private struct CategoryHeader: View {
    let item: GroupItem

    var body: some View {
        HStack(spacing: 16) {
            IconTile(symbol: item.group.symbol, tint: item.group.tint, size: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.group.title).font(.title2.weight(.semibold))
                Text(item.group.summary).foregroundStyle(.secondary)
                if !item.formats.isEmpty {
                    Text("\(item.formats.count) extension\(item.formats.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer()
        }
        .padding(.vertical, 6)
    }
}

private struct OpenWithRow: View {
    @Environment(AppModel.self) private var model
    let item: GroupItem

    var body: some View {
        LabeledContent {
            if item.group.isReadOnly {
                Label("View Only", systemImage: "lock.fill").foregroundStyle(.secondary)
            } else {
                AppPicker(
                    selection: Binding(get: { model.groupChoice(item.group) }, set: { model.setGroup(item.group, $0) }),
                    options: model.options(for: item.id, selected: model.draft.groups[item.id]),
                    accessibilityName: "App for \(item.group.title)")
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.group.isNoExtension ? "Open text files with" : "Open with")
                    .font(.headline)
                Text(item.group.isReadOnly
                    ? "macOS chooses the app for these files."
                    : "Not Set leaves the choice to macOS.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Shown inside the category it applies to.
private struct DriftBanner: View {
    @Environment(AppModel.self) private var model
    let item: GroupItem
    let extensions: [String]

    var body: some View {
        // Each extension's own choice: an extension with its own app may differ from the category.
        let chosenApps = Set(extensions.compactMap { ext -> String? in
            if case .drift(_, let chosen) = model.status(ext: ext) { return chosen.lowercased() }
            return nil
        })
        let target = chosenApps.count == 1 ? model.name(for: chosenApps.first) : "the apps you chose"
        let list = extensions.map { $0.isEmpty ? "files without extension" : ".\($0)" }
        let shown = list.prefix(5).joined(separator: " ") + (list.count > 5 ? " +\(list.count - 5)" : "")
        let canFix = model.fixable(extensions)
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.group.isNoExtension
                        ? "Files without an extension don't open in \(target)"
                        : (extensions.count == 1
                            ? "1 extension doesn't open in \(target)"
                            : "\(extensions.count) extensions don't open in \(target)"))
                        .font(.headline)
                    if !item.group.isNoExtension {
                        Text(shown).font(.callout.monospaced()).foregroundStyle(.secondary)
                    }
                    Text(canFix
                        ? "Another app may have taken them over. Fix sets them back."
                        : "FileRouter's setting is saved, but macOS isn't using it yet. Try Refresh in a moment, or log out and back in.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if canFix {
                    Button("Fix…") { model.beginApply() }
                        .help("Review the changes that set these back")
                } else {
                    Button("Refresh") { model.refresh() }
                }
            }
            .padding(.vertical, 4)
        }
    }
}

/// The chosen app isn't installed. FileRouter leaves these types alone until another app is chosen.
private struct MissingAppBanner: View {
    @Environment(AppModel.self) private var model
    let item: GroupItem
    let extensions: [String]

    var body: some View {
        let apps = Set(extensions.compactMap { ext -> String? in
            if case .appMissing(let chosen) = model.status(ext: ext) { return chosen }
            return nil
        })
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "questionmark.app.dashed")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text("App not installed: \(apps.sorted().joined(separator: ", "))").font(.headline)
                    Text(extensions.map { ".\($0)" }.joined(separator: " "))
                        .font(.callout.monospaced()).foregroundStyle(.secondary)
                    Text("These are left as they are. Choose another app for them.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        }
    }
}

private struct ReadOnlyNote: View {
    var body: some View {
        Label {
            Text("These files install software or mount disks, so macOS keeps them with the apps it chooses. FileRouter only shows what opens them.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "lock.fill").foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

private struct AddExtensionButton: View {
    @Environment(AppModel.self) private var model
    let groupID: String

    var body: some View {
        Button {
            model.flow = .addExtension(groupID)
        } label: {
            Label("Add Extension…", systemImage: "plus.circle")
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 2)
    }
}

// MARK: Toolbar

private struct Toolbar: ToolbarContent {
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                model.beginUndo()
            } label: {
                Label("Undo Last Apply", systemImage: "arrow.uturn.backward")
            }
            .disabled(!model.canUndo || !model.canAct)
            .help("Undo the last change FileRouter applied")

            Button {
                model.showHistory()
            } label: {
                Label("History", systemImage: "clock.arrow.circlepath")
            }
            .disabled(!model.canAct)
            .help("Every change FileRouter made, with Undo Back to Here")

            Button {
                model.refresh()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(model.isLoading || !model.canAct)
            .help("Read the current settings again")

            Menu {
                Button("Show Settings File in Finder", systemImage: "doc.text") { model.revealSettingsFile() }
                Button("Show Snapshots in Finder", systemImage: "clock.arrow.circlepath") { model.revealSnapshots() }
                Divider()
                Button("Refresh File Icons…", systemImage: "arrow.triangle.2.circlepath") { model.refreshFinderIcons() }
                Divider()
                // Review 2, L1: each item has its own explanation.
                Button("Stop Managing All Types…", systemImage: "arrow.counterclockwise") { model.stopManagingAll() }
                    .help("Every type FileRouter manages goes back to how it was before FileRouter, and your choices are cleared. Types other apps changed since are left alone. You'll review it first.")
                Divider()
                Button("Uninstall FileRouter…", systemImage: "trash") { model.beginUninstall() }
                    .help("Puts every type FileRouter manages back, makes macOS forget FileRouter Helper, then moves FileRouter to the Trash. You'll review it first.")
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .help("More")
        }
    }
}

// MARK: Rows

private struct FormatRow: View {
    @Environment(AppModel.self) private var model
    let format: FormatItem
    let group: TypeGroup

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: model.icons.file(uti: format.resolved?.uti, ext: format.ext))
                .resizable()
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("." + format.ext).font(.body.monospaced())
                    if format.isCustom { Pill(text: "Custom", tint: .accentColor) }
                }
                FormatStatusLine(format: format, group: group)
                    .help(model.formatHelp(format))
                if let warning = model.warning(for: format.ext) {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if !group.isReadOnly {
                AppPicker(
                    selection: Binding(get: { model.formatChoice(format.ext) }, set: { model.setFormat(format.ext, $0) }),
                    options: model.options(for: group.id, selected: model.draft.overrides[format.ext]),
                    inheritLabel: model.inheritLabel(for: group),
                    accessibilityName: "App for .\(format.ext)")
                .disabled(model.configProblem != nil)
            }
            if format.isCustom {
                Button {
                    model.removeExtension(format.ext, from: group.id)
                } label: {
                    Image(systemName: "minus.circle.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Remove .\(format.ext) from this category")
                .accessibilityLabel("Remove .\(format.ext)")
            }
        }
        .padding(.vertical, 2)
    }
}

/// What opens a format now, and how that compares with the choice in the menu next to it.
private struct FormatStatusLine: View {
    @Environment(AppModel.self) private var model
    let format: FormatItem
    let group: TypeGroup

    var body: some View {
        HStack(spacing: 4) {
            if model.isLoading && model.actual.isEmpty {
                Text("Checking…").foregroundStyle(.secondary)
            } else {
                let ext = format.ext
                // FileRouter Helper is shown as the app files really go to (review 2, L7).
                let nowName = { (now: String?) in now.map { model.name(for: model.realApp($0, ext: ext)) } ?? "no app" }
                switch model.status(ext: ext) {
                case .unmanaged(let now):
                    Text(now.map { _ in "Opens in \(nowName(now))" } ?? "No app opens it yet")
                        .foregroundStyle(.secondary)
                case .matches(let chosen):
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Opens in \(model.name(for: chosen))").foregroundStyle(.secondary)
                case .pending(let now, let chosen):
                    Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(.tint)
                    Text("Opens in \(nowName(now)) now")
                        .foregroundStyle(.secondary)
                    Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                    Text(model.pendingText(ext: ext, chosen: chosen)).foregroundStyle(.tint)
                case .releasing(let now):
                    Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(.tint)
                    Text("Opens in \(nowName(now)) now").foregroundStyle(.secondary)
                    Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                    Text("back to how it was before FileRouter after you apply").foregroundStyle(.tint)
                case .drift(let now, let chosen):
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(now?.lowercased() == chosen.lowercased()
                        ? "Opens in \(model.name(for: chosen)) directly, not through FileRouter Helper"
                        : "Opens in \(nowName(now)), not \(model.name(for: chosen))")
                        .foregroundStyle(.orange)
                case .appMissing(let chosen):
                    Image(systemName: "questionmark.app.dashed").foregroundStyle(.orange)
                    Text("\(chosen) isn't installed").foregroundStyle(.orange)
                }
            }
            if let notes = model.formatNotes(format) {
                Text("· \(notes)").foregroundStyle(.tertiary)
            }
        }
        .font(.caption)
        .lineLimit(1)
    }
}

private struct NoExtensionDetails: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Label {
            Text("macOS won't let an app open files without an extension by default. FileRouter Helper receives them instead, sends text files to the app you choose, and quits. It never runs in the background.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "info.circle").foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)

        FormatStatusLineNoExtension()

        Picker(
            "Files that aren't text",
            selection: Binding(get: { model.draft.binaryAction }, set: { model.setBinaryAction($0) })
        ) {
            Label("Show in Finder", systemImage: "folder").tag(BinaryAction.reveal)
            Label("Open in the Same App", systemImage: "doc.text").tag(BinaryAction.editor)
            Label("Open in TextEdit", systemImage: "character.cursor.ibeam").tag(BinaryAction.original)
        }

        HelperStatusLine()
    }
}

/// Status for files without extension, mapping the helper to the app it forwards to.
private struct FormatStatusLineNoExtension: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        LabeledContent {
            switch model.status(ext: "") {
            case .matches(let chosen):
                Label("Opens in \(model.name(for: chosen))", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .pending(_, let chosen):
                Label("Opens in \(model.name(for: chosen)) after you apply", systemImage: "circle.fill")
                    .foregroundStyle(.tint)
            case .releasing:
                Label("Back to how it was before FileRouter after you apply", systemImage: "circle.fill")
                    .foregroundStyle(.tint)
            case .drift(let now, _):
                Label("Opens in \(now.map { model.name(for: $0) } ?? "no app")", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            case .unmanaged(let now):
                Text("Opens in \(now.map { model.name(for: $0) } ?? "no app")").foregroundStyle(.secondary)
            case .appMissing(let chosen):
                Label("\(chosen) isn't installed", systemImage: "questionmark.app.dashed").foregroundStyle(.orange)
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Files without an extension right now")
                Text("For example LICENSE, Makefile or .zshrc")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }
}

private struct HelperStatusLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let (symbol, tint, text): (String, Color, String) = {
            if !model.helperIsBundled {
                return ("exclamationmark.triangle.fill", .orange, "FileRouter Helper is missing. Reinstall FileRouter in your Applications folder.")
            }
            if let warning = model.locationWarning {
                return ("exclamationmark.triangle.fill", .orange, warning)
            }
            if model.helperStatus?.isCurrent == true {
                return ("checkmark.seal.fill", .green, "FileRouter Helper is ready.")
            }
            if model.draft.groups[Catalog.noExtensionID] == nil {
                return ("info.circle", .secondary, "FileRouter Helper is only used once you choose an app above.")
            }
            return ("clock", .secondary, "FileRouter Helper will be registered when you apply. This adds about 12 seconds.")
        }()
        Label {
            Text(text).font(.caption).foregroundStyle(.secondary)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
    }
}

// MARK: Helper notice

/// After FileRouter was moved and set its helper up again (or couldn't), or found it in another copy.
private struct HelperNoticeBar: View {
    @Environment(AppModel.self) private var model
    let notice: HelperNotice

    var body: some View {
        NoticeBar(symbol: "arrow.triangle.2.circlepath.circle.fill", text: notice.text) {
            if notice.canTakeOver {
                Button("Use This Copy") { model.repairHelperIfMoved(takeOver: true) }
                    .disabled(!model.canAct)
                Button("Keep the Other") { model.dismissHelperNotice() }
            } else {
                Button("OK") { model.dismissHelperNotice() }
            }
        }
    }
}

/// FileRouter 1.3 may have cleared the choices while uninstalling (review 2, C2).
private struct ClearedChoicesBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let when = model.clearedChoices.map { $0.record.date.formatted(date: .abbreviated, time: .shortened) } ?? ""
        NoticeBar(
            symbol: "arrow.uturn.backward.circle.fill",
            text: "Your choices were cleared on \(when). If you didn't use Stop Managing All Types then, FileRouter 1.3 did it while uninstalling. Restoring them changes no file type until you apply."
        ) {
            Button("Restore Choices") { model.restoreClearedChoices() }
                .disabled(!model.canAct)
            Button("Keep Cleared") { model.dismissClearedChoices() }
        }
    }
}

/// After an upgrade or reinstall: types were put back, choices kept (review 2, M12, owner decision D2).
private struct UpdatedBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NoticeBar(
            symbol: "sparkles",
            text: "FileRouter was updated or reinstalled, so it put your file types back first. Your choices are kept. Apply them to set your file types again."
        ) {
            Button("Review and Apply…") { model.beginApply() }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canAct)
        }
    }
}

private struct NoticeBar<Buttons: View>: View {
    let symbol: String
    let text: String
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(.tint)
                Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer()
                buttons
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            Divider()
        }
        .background(.bar)
    }
}

// MARK: Pending bar

private struct PendingBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let switching = model.switchingChanges.count
        let lockIns = model.lockInChanges.count
        let title: String = {
            if switching > 0 {
                return model.draft == model.saved
                    ? "\(switching) file type\(switching == 1 ? "" : "s") to set back"
                    : "\(switching) change\(switching == 1 ? "" : "s") ready"
            }
            if lockIns > 0 { return "\(lockIns) file type\(lockIns == 1 ? "" : "s") to lock in" }
            return "Settings changed"
        }()
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                Image(systemName: "square.and.pencil.circle.fill")
                    .font(.title)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.headline)
                    Text("Nothing changes until you apply.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Discard") { model.discard() }
                    .disabled(model.draft == model.saved || !model.canAct)
                Button("Review and Apply…") { model.beginApply() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.canAct)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(.bar)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
