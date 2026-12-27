import AppKit
import FileRouterCore
import FileRouterPlatform
import Observation
import UniformTypeIdentifiers

struct FormatItem: Identifiable, Hashable {
    let ext: String
    let resolved: ResolvedFormat?
    let isCustom: Bool
    var id: String { ext }
    var warning: String? { Catalog.warnings[ext] }
}

struct GroupItem: Identifiable {
    let group: TypeGroup
    let formats: [FormatItem]
    var id: String { group.id }
}

struct ChangeRow: Identifiable {
    let id: String
    let label: String
    let uti: String?
    let ext: String
    /// Bundle ID opening it now (nil = nothing / macOS default).
    let from: String?
    /// Bundle ID afterwards (nil = back to macOS default).
    let to: String?
    let viaHelper: Bool
    let isRelease: Bool
    /// Already opens in the chosen app; the change only saves it so other apps can't take it over.
    let isLockIn: Bool
    let warnings: [String]
}

enum AppChoice: Hashable {
    case inherit
    case unset
    case app(String)
    case other
}

enum Flow: Identifiable {
    case changes
    case addExtension(String)
    case guide

    var id: String {
        switch self {
        case .changes: "changes"
        case .addExtension(let g): "add-\(g)"
        case .guide: "guide"
        }
    }
}

enum Stage {
    case review
    case working
    case applied(ApplyReport)
    case undoReview(UndoPreview)
    case undone(UndoReport)
    case failed(String)
}

@MainActor
@Observable
final class AppModel {
    private(set) var groups: [GroupItem] = []
    private(set) var draft = RouterConfig()
    private(set) var saved = RouterConfig()
    private(set) var actual: [String: String] = [:]
    private(set) var candidates: [String: [AppRef]] = [:]
    private(set) var extraApps: [AppRef] = []
    private(set) var changes: [ChangeRow] = []
    private(set) var planError: String?
    private(set) var isLoading = true
    private(set) var canUndo = false
    private(set) var helperStatus: HelperStatus?
    private(set) var stage: Stage = .review
    private(set) var progress = ""
    var search = "" {
        didSet { keepSelectionVisible() }
    }
    var expanded: Set<String> = []
    /// Category shown in the detail pane.
    var selection: String? = Catalog.groups.first?.id
    var flow: Flow?
    var alert: String?

    @ObservationIgnored let icons = IconCache()
    @ObservationIgnored let engine: Engine
    @ObservationIgnored private var appCache: [String: AppRef?] = [:]

    init() {
        let helpers = Bundle.main.bundleURL.appending(path: "Contents/Helpers")
        let cli = helpers.appending(path: "filerouter")
        let helper = helpers.appending(path: "FileRouter Helper.app")
        let hasCLI = FileManager.default.isExecutableFile(atPath: cli.path)
        let hasHelper = FileManager.default.fileExists(atPath: helper.path)
        engine = Engine(
            helperAppURL: hasHelper ? helper : nil,
            resolver: hasCLI ? Resolvers.child(executable: cli) : Resolvers.inProcess)
        loadConfig()
        refresh()
        // Show the guide once, the first time FileRouter opens.
        if !UserDefaults.standard.bool(forKey: Self.guideShownKey) {
            UserDefaults.standard.set(true, forKey: Self.guideShownKey)
            flow = .guide
        }
    }

    private static let guideShownKey = "didShowGuide"

    func showGuide() { flow = .guide }

    // MARK: Derived state

    var hasPendingWork: Bool { !changes.isEmpty || draft != saved }
    var switchingChanges: [ChangeRow] { changes.filter { !$0.isLockIn } }
    var lockInChanges: [ChangeRow] { changes.filter(\.isLockIn) }

    /// Plain reasons for choices that change nothing in macOS right now.
    var quietChoiceNotes: [String] {
        var notes: [String] = []
        let excludedNoApp = draft.excluded.subtracting(saved.excluded).filter { actual[$0] == nil }.sorted()
        if !excludedNoApp.isEmpty {
            let list = excludedNoApp.map { ".\($0)" }.joined(separator: " ")
            notes.append("\(list) \(excludedNoApp.count == 1 ? "is" : "are") left to macOS. No app opens \(excludedNoApp.count == 1 ? "it" : "them") today, so nothing changes now.")
        }
        let excludedWithApp = draft.excluded.subtracting(saved.excluded).filter { actual[$0] != nil }.sorted()
        if !excludedWithApp.isEmpty {
            let list = excludedWithApp.map { ".\($0)" }.joined(separator: " ")
            notes.append("\(list) \(excludedWithApp.count == 1 ? "is" : "are") left to macOS and keep\(excludedWithApp.count == 1 ? "s" : "") opening in the app it uses now.")
        }
        return notes
    }

    struct SettingChange: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let detail: String
    }

    /// What changed in FileRouter's own settings since the last apply, in plain words.
    /// Some of these change no file type (for example Not Set on an extension nothing opens).
    var settingChanges: [SettingChange] {
        var out: [SettingChange] = []
        func appName(_ id: String?) -> String { id.map { name(for: $0) } ?? "Not Set" }
        for g in Catalog.groups where draft.groups[g.id] != saved.groups[g.id] {
            out.append(SettingChange(
                id: "group-\(g.id)", symbol: g.symbol, title: g.title,
                detail: "\(appName(saved.groups[g.id])) → \(appName(draft.groups[g.id]))"))
        }
        func label(_ ext: String, _ c: RouterConfig) -> String {
            if c.excluded.contains(ext) { return "Not Set (macOS decides)" }
            if let id = c.overrides[ext] { return name(for: id) }
            return "Same as category"
        }
        let exts = Set(draft.overrides.keys).union(saved.overrides.keys).union(draft.excluded).union(saved.excluded)
        for ext in exts.sorted() where label(ext, draft) != label(ext, saved) {
            out.append(SettingChange(
                id: "ext-\(ext)", symbol: "doc", title: ".\(ext)",
                detail: "\(label(ext, saved)) → \(label(ext, draft))"))
        }
        for g in Catalog.groups {
            let before = Set(saved.custom[g.id] ?? []), after = Set(draft.custom[g.id] ?? [])
            for ext in after.subtracting(before).sorted() {
                out.append(SettingChange(id: "add-\(ext)", symbol: "plus.circle", title: ".\(ext)", detail: "Added to \(g.title)"))
            }
            for ext in before.subtracting(after).sorted() {
                out.append(SettingChange(id: "rm-\(ext)", symbol: "minus.circle", title: ".\(ext)", detail: "Removed from \(g.title)"))
            }
        }
        if draft.binaryAction != saved.binaryAction {
            func text(_ a: BinaryAction) -> String {
                switch a {
                case .reveal: "Show in Finder"
                case .editor: "Open in the same app"
                case .original: "Open in TextEdit"
                }
            }
            out.append(SettingChange(
                id: "binary", symbol: "doc.badge.ellipsis", title: "Files that aren't text",
                detail: "\(text(saved.binaryAction)) → \(text(draft.binaryAction))"))
        }
        return out
    }
    /// Nothing edited, yet the system differs from what was applied: another app took types over.
    var showsDriftBanner: Bool { draft == saved && !changes.isEmpty && !isLoading }
    var helperIsBundled: Bool { engine.helperAppURL != nil }

    var visibleGroups: [GroupItem] {
        let q = normalizedSearch
        guard !q.isEmpty else { return groups }
        return groups.filter { g in
            g.group.title.lowercased().contains(q) || g.formats.contains { $0.ext.contains(q) }
                || (g.group.isNoExtension && ("no extension".contains(q) || "license makefile zshrc".contains(q)))
        }
    }

    func visibleFormats(_ item: GroupItem) -> [FormatItem] {
        let q = normalizedSearch
        guard !q.isEmpty, !item.group.title.lowercased().contains(q) else { return item.formats }
        return item.formats.filter { $0.ext.contains(q) }
    }

    private var normalizedSearch: String {
        var q = search.trimmingCharacters(in: .whitespaces).lowercased()
        while q.hasPrefix(".") { q.removeFirst() }
        return q
    }

    var selectedGroup: GroupItem? { groups.first { $0.id == selection } }

    /// While searching, show a matching category instead of one that's filtered out.
    private func keepSelectionVisible() {
        let visible = visibleGroups
        if !visible.contains(where: { $0.id == selection }), let first = visible.first {
            selection = first.id
        }
    }

    func isExpanded(_ id: String) -> Bool { expanded.contains(id) || !normalizedSearch.isEmpty }

    func setExpanded(_ id: String, _ value: Bool) {
        if value { expanded.insert(id) } else { expanded.remove(id) }
    }

    // MARK: Apps and labels

    func app(for bundleID: String?) -> AppRef? {
        guard let bundleID else { return nil }
        let key = bundleID.lowercased()
        if let cached = appCache[key] { return cached }
        let found = (candidates.values.joined().first { $0.id == key }) ?? extraApps.first { $0.id == key }
            ?? AppDirectory.app(bundleID: bundleID)
        appCache[key] = found
        return found
    }

    func name(for bundleID: String?) -> String {
        guard let bundleID else { return "macOS Default" }
        return app(for: bundleID)?.name ?? bundleID
    }

    func options(for groupID: String, selected: String?) -> [AppRef] {
        var list = candidates[groupID] ?? []
        for a in extraApps where !list.contains(where: { $0.id == a.id }) { list.append(a) }
        if let s = selected, !list.contains(where: { $0.id == s.lowercased() }), let ref = app(for: s) {
            list.insert(ref, at: 0)
        }
        return list
    }

    func extensionsLine(_ item: GroupItem) -> String {
        if item.group.isNoExtension { return item.group.summary }
        let exts = item.formats.map { "." + $0.ext }
        let shown = exts.prefix(7).joined(separator: "  ")
        return exts.count > 7 ? "\(shown)  +\(exts.count - 7) more" : shown
    }

    struct AppUsage: Identifiable {
        /// nil = no app opens these formats.
        let bundleID: String?
        let count: Int
        let extensions: [String]
        var id: String { bundleID ?? "" }
    }

    /// Which apps open the formats in a group right now, most formats first.
    func usage(_ item: GroupItem) -> [AppUsage] {
        let exts = item.group.isNoExtension ? [""] : item.formats.map(\.ext)
        var byApp: [String: [String]] = [:]
        for ext in exts { byApp[actual[ext] ?? "", default: []].append(ext) }
        return byApp.map { AppUsage(bundleID: $0.key.isEmpty ? nil : $0.key, count: $0.value.count, extensions: $0.value) }
            .sorted {
                if ($0.bundleID == nil) != ($1.bundleID == nil) { return $1.bundleID == nil }
                return $0.count != $1.count ? $0.count > $1.count : name(for: $0.bundleID) < name(for: $1.bundleID)
            }
    }

    /// Groups under their section headings, for the window.
    var visibleSections: [(section: CatalogSection, groups: [GroupItem])] {
        let visible = visibleGroups
        return CatalogSection.allCases.compactMap { s in
            let gs = visible.filter { $0.group.section == s }
            return gs.isEmpty ? nil : (s, gs)
        }
    }

    /// "Now opens in Xcode" style summary for a group, from what macOS actually does.
    func nowLine(_ item: GroupItem) -> String? {
        let exts = item.group.isNoExtension ? [""] : item.formats.map(\.ext)
        guard !exts.isEmpty else { return nil }
        var counts: [String: Int] = [:]
        var unassigned = 0
        for ext in exts {
            if let app = actual[ext] { counts[app, default: 0] += 1 } else { unassigned += 1 }
        }
        let ranked = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        let none = unassigned > 0 ? "\(unassigned) with no app" : nil
        guard let top = ranked.first else { return "No app opens these yet" }
        let lead = ranked.count == 1 ? "Opens in \(name(for: top.key))" : "Mostly opens in \(name(for: top.key))"
        let others = ranked.count > 1 ? "\(ranked.count - 1) other app\(ranked.count > 2 ? "s" : "")" : nil
        return ([lead] + [others, none].compactMap { $0 }).joined(separator: " · ")
    }

    enum FormatStatus {
        /// Nothing chosen in FileRouter; macOS decides.
        case unmanaged(now: String?)
        /// Opens with the chosen app.
        case matches(String)
        /// You changed the choice; it takes effect when you apply.
        case pending(now: String?, chosen: String)
        /// Applied, but something else opens it now (taken over, or not effective yet).
        case drift(now: String?, chosen: String)
    }

    /// The app chosen for an extension in `config` ("" = files without extension), or nil if unmanaged.
    private func chosen(_ ext: String, _ group: TypeGroup, in config: RouterConfig) -> String? {
        guard !group.isReadOnly else { return nil }
        if group.isNoExtension { return config.groups[group.id] }
        if config.excluded.contains(ext) { return nil }
        return config.overrides[ext] ?? config.groups[group.id]
    }

    /// What LaunchServices should report: files without extension go to the helper.
    private func expected(_ chosen: String, _ group: TypeGroup) -> String {
        (group.isNoExtension ? Identity.helperBundleID : chosen).lowercased()
    }

    func status(ext: String, in group: TypeGroup) -> FormatStatus {
        let now = actual[ext]
        let wanted = chosen(ext, group, in: draft)
        let applied = chosen(ext, group, in: saved)
        guard let wanted else { return .unmanaged(now: now) }
        if now == expected(wanted, group) { return .matches(wanted) }
        if wanted.lowercased() != applied?.lowercased() { return .pending(now: now, chosen: wanted) }
        return .drift(now: now, chosen: wanted)
    }

    func formatStatus(_ f: FormatItem, in group: TypeGroup) -> FormatStatus { status(ext: f.ext, in: group) }

    struct Health {
        var drift: [String] = []
        var pending: [String] = []
        var matching = 0
        var total = 0
    }

    /// How many extensions in a category match, wait for apply, or were taken over.
    func health(_ item: GroupItem) -> Health {
        var h = Health()
        guard !actual.isEmpty else { return h }
        let exts = item.group.isNoExtension ? [""] : item.formats.map(\.ext)
        for ext in exts {
            h.total += 1
            switch status(ext: ext, in: item.group) {
            case .drift: h.drift.append(ext)
            case .pending: h.pending.append(ext)
            case .matches: h.matching += 1
            case .unmanaged: break
            }
        }
        return h
    }

    /// Second line in the sidebar: the chosen app.
    func sidebarSubtitle(_ item: GroupItem) -> String {
        if item.group.isReadOnly { return "View only" }
        guard let id = draft.groups[item.id] else { return "Not set" }
        return name(for: id)
    }

    /// Small note after the status: "own app" when the extension doesn't follow its category.
    func formatNotes(_ f: FormatItem) -> String? {
        if draft.excluded.contains(f.ext) { return "not set, macOS decides" }
        return draft.overrides[f.ext] != nil ? "own app" : nil
    }

    /// Hover text for an extension, in plain words.
    func formatHelp(_ f: FormatItem) -> String {
        guard let r = f.resolved else { return "macOS doesn't recognise .\(f.ext)." }
        if r.isDynamic {
            return "No app on this Mac officially supports .\(f.ext), so FileRouter sets it by its extension. It works the same."
        }
        return "macOS file type: \(r.uti)"
    }

    // MARK: Choices

    func groupChoice(_ g: TypeGroup) -> AppChoice {
        guard let id = draft.groups[g.id] else { return .unset }
        return .app(app(for: id)?.bundleID ?? id)
    }

    func setGroup(_ g: TypeGroup, _ choice: AppChoice) {
        switch choice {
        case .app(let id): draft.groups[g.id] = id
        case .unset, .inherit: draft.groups[g.id] = nil
        case .other:
            pickOtherApp { [weak self] id in self?.draft.groups[g.id] = id; self?.recompute() }
            return
        }
        recompute()
    }

    func formatChoice(_ ext: String) -> AppChoice {
        if draft.excluded.contains(ext) { return .unset }
        guard let id = draft.overrides[ext] else { return .inherit }
        return .app(app(for: id)?.bundleID ?? id)
    }

    func setFormat(_ ext: String, _ choice: AppChoice) {
        switch choice {
        case .app(let id):
            draft.overrides[ext] = id
            draft.excluded.remove(ext)
        case .inherit:
            draft.overrides[ext] = nil
            draft.excluded.remove(ext)
        case .unset:
            draft.overrides[ext] = nil
            draft.excluded.insert(ext)
        case .other:
            pickOtherApp { [weak self] id in
                self?.draft.overrides[ext] = id
                self?.draft.excluded.remove(ext)
                self?.recompute()
            }
            return
        }
        recompute()
    }

    func inheritLabel(for group: TypeGroup) -> String {
        guard let id = draft.groups[group.id] else { return "Same as Group (Not Set)" }
        return "Same as Group (\(name(for: id)))"
    }

    func setBinaryAction(_ action: BinaryAction) {
        draft.binaryAction = action
        recompute()
    }

    func addExtension(_ ext: String, to groupID: String) {
        draft.custom[groupID, default: []].append(ext)
        buildGroups()
        expanded.insert(groupID)
        refresh()
    }

    func removeExtension(_ ext: String, from groupID: String) {
        draft.custom[groupID]?.removeAll { $0 == ext }
        if draft.custom[groupID]?.isEmpty == true { draft.custom[groupID] = nil }
        draft.overrides[ext] = nil
        draft.excluded.remove(ext)
        buildGroups()
        recompute()
    }

    func discard() {
        draft = saved
        buildGroups()
        recompute()
    }

    func resetAll() {
        draft.groups = [:]
        draft.overrides = [:]
        draft.excluded = []
        recompute()
        if hasPendingWork { beginApply() }
    }

    private func pickOtherApp(_ done: @escaping (String) -> Void) {
        // Run after the menu closes; a modal panel from inside a menu action misbehaves.
        Task { @MainActor in
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.prompt = "Choose"
            panel.message = "Choose the app to open these files with."
            guard panel.runModal() == .OK, let url = panel.url, let ref = AppDirectory.app(at: url) else { return }
            guard ref.id != Identity.helperBundleID, ref.id != Identity.appBundleID else {
                alert = "FileRouter can't open files itself. Choose an editor or viewer."
                return
            }
            if !extraApps.contains(where: { $0.id == ref.id }) { extraApps.append(ref) }
            done(ref.bundleID)
        }
    }

    // MARK: Loading

    private func loadConfig() {
        do {
            saved = try ConfigStore().load()
        } catch {
            alert = "Your settings file couldn't be read, so FileRouter started with defaults. (\(error.localizedDescription))"
            saved = RouterConfig()
        }
        draft = saved
        buildGroups()
    }

    private func buildGroups() {
        groups = Catalog.groups.map { g in
            let formats = g.isNoExtension ? [] : draft.extensions(of: g).map {
                FormatItem(ext: $0, resolved: TypeResolver.resolve($0), isCustom: !g.extensions.contains($0))
            }
            return GroupItem(group: g, formats: formats)
        }
    }

    func refresh() {
        isLoading = true
        let engine = engine
        let perGroup = groups.map { ($0.id, $0.group.isNoExtension ? [""] : $0.formats.map(\.ext)) }
        let exts = perGroup.flatMap(\.1)
        Task {
            let result = await Task.detached {
                var actual = engine.actualApps(for: exts)
                // Right after an install or lsd restart, LaunchServices can briefly answer with the
                // fallback app. If our helper entry exists but isn't used yet, ask again for a few seconds.
                let helperEntry = ((try? HandlerStore(paths: engine.paths).readFromDisk()) ?? [])
                    .contains { $0.key == Desired.noExtensionKey && $0.roleAll?.lowercased() == Identity.helperBundleID }
                var tries = 0
                while helperEntry, actual[""] != Identity.helperBundleID, tries < 8 {
                    try? await Task.sleep(for: .milliseconds(500))
                    tries += 1
                    if let now = engine.actualApps(for: [""])[""] { actual[""] = now }
                }
                var cands: [String: [AppRef]] = [:]
                for (id, e) in perGroup { cands[id] = AppDirectory.candidates(forExtensions: e) }
                let canUndo = ((try? engine.undoPreview()) ?? nil) != nil
                return (actual, cands, engine.helperStatus(), canUndo)
            }.value
            actual = result.0
            candidates = result.1
            helperStatus = result.2
            canUndo = result.3
            appCache = [:]
            isLoading = false
            recompute()
        }
    }

    private func recompute() {
        do {
            let planned = try engine.plan(draft, actual: actual)
            changes = planned.changes.map { row(for: $0, planned) }
            planError = nil
        } catch {
            changes = []
            planError = "\(error)"
        }
    }

    private func row(for change: Change, _ planned: PlannedApply) -> ChangeRow {
        let exts = planned.desired.extensions[change.key] ?? TypeResolver.probeExtension(for: change.key).map { [$0] } ?? []
        let target = change.after.first?.roleAll
        // Show the "from" app of an extension that actually changes (.cxx, not .cpp).
        let first = exts.first { actual[$0] != target } ?? exts.first ?? ""
        let label = change.key == Desired.noExtensionKey
            ? "Files without extension"
            : (exts.isEmpty ? TypeResolver.label(for: change.key) : exts.map { "." + $0 }.joined(separator: "  "))
        let to = change.after.first?.roleAll
        let viaHelper = change.key == Desired.noExtensionKey && to == Identity.helperBundleID
        var uti: String?
        if case .contentType(let id) = change.key { uti = id }
        let lockIn = to != nil && !exts.isEmpty && exts.allSatisfy { actual[$0] == to?.lowercased() }
        return ChangeRow(
            id: change.key.description, label: label, uti: uti, ext: first, from: actual[first],
            to: viaHelper ? draft.helperEditor : to, viaHelper: viaHelper,
            isRelease: planned.desired.handlers[change.key] == nil, isLockIn: lockIn,
            warnings: exts.compactMap { Catalog.warnings[$0] })
    }

    // MARK: Apply and undo

    func beginApply() {
        stage = .review
        flow = .changes
    }

    func confirmApply() {
        stage = .working
        progress = "Starting…"
        let engine = engine, config = draft, actual = actual
        Task {
            do {
                let report = try await Task.detached {
                    try engine.apply(config, actual: actual) { message in
                        Task { @MainActor [weak self] in self?.progress = message }
                    }
                }.value
                saved = config
                stage = .applied(report)
            } catch {
                stage = .failed("\(error)")
            }
            refresh()
        }
    }

    /// Fallback for types the direct write didn't change: the macOS API, which asks the user.
    func askMacOS(_ failures: [Verification]) {
        Task {
            for v in failures {
                guard case .contentType(let uti) = v.key, v.key != Desired.noExtensionKey,
                    let type = UTType(uti), let app = app(for: v.expected)
                else { continue }
                do {
                    try await NSWorkspace.shared.setDefaultApplication(at: app.url, toOpen: type)
                } catch {
                    alert = "macOS didn't change \(TypeResolver.label(for: v.key)): \(error.localizedDescription)"
                }
            }
            try? await Task.sleep(for: .seconds(1))
            flow = nil
            refresh()
        }
    }

    func beginUndo() {
        do {
            guard let preview = try engine.undoPreview() else {
                alert = "There's nothing to undo."
                return
            }
            stage = .undoReview(preview)
            flow = .changes
        } catch {
            alert = "\(error)"
        }
    }

    func confirmUndo() {
        stage = .working
        progress = "Starting…"
        let engine = engine
        Task {
            do {
                let report = try await Task.detached {
                    try engine.undo { message in
                        Task { @MainActor [weak self] in self?.progress = message }
                    }
                }.value
                loadConfig()
                stage = .undone(report)
            } catch {
                stage = .failed("\(error)")
            }
            refresh()
        }
    }

    func closeFlow() { flow = nil }

    // MARK: Finder icons

    /// Finder caches file icons, so they can keep showing the previous app's icon after a change.
    /// Relaunching Finder redraws them. Only runs after the user confirms.
    func refreshFinderIcons() {
        let alert = NSAlert()
        alert.messageText = "Refresh File Icons?"
        alert.informativeText = "macOS keeps old file icons cached after the default app changes. FileRouter will restart your icon service and relaunch Finder. Your Finder windows will close and reopen. Nothing else is affected.\n\nPart of the cache belongs to the system and only clears when you log out or restart. If icons still look old, that's the reason; the files still open in the right app."
        alert.addButton(withTitle: "Relaunch Finder")
        alert.addButton(withTitle: "Cancel")
        alert.icon = NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        // The per-user icon agent first (launchd restarts it; the system copy is left alone),
        // then Finder, so Finder asks the fresh agent for icons.
        func killall(_ name: String) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            p.arguments = ["-u", NSUserName(), name]
            p.standardError = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
        }
        do {
            try killall("iconservicesagent")
            Thread.sleep(forTimeInterval: 0.5)
            try killall("Finder")
        } catch {
            self.alert = "Couldn't relaunch Finder: \(error.localizedDescription)"
            return
        }
        // macOS restarts Finder by itself; make sure it's back in case it didn't.
        Task {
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
        if FileManager.default.fileExists(atPath: file.path) {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } else {
            alert = "There's no settings file yet. It's created the first time you apply changes."
        }
    }

    func revealSnapshots() {
        let dir = engine.paths.snapshotsDirectory
        if FileManager.default.fileExists(atPath: dir.path) {
            NSWorkspace.shared.activateFileViewerSelecting([dir])
        } else {
            alert = "No snapshots yet. One is saved before every change."
        }
    }
}

@MainActor
final class IconCache {
    private var apps: [String: NSImage] = [:]
    private var menuApps: [String: NSImage] = [:]
    private var files: [String: NSImage] = [:]

    func app(_ ref: AppRef) -> NSImage {
        if let i = apps[ref.id] { return i }
        let i = NSWorkspace.shared.icon(forFile: ref.url.path)
        apps[ref.id] = i
        return i
    }

    /// Menus draw images at their own size, so give them a 16 pt copy.
    func menuIcon(_ ref: AppRef) -> NSImage {
        if let i = menuApps[ref.id] { return i }
        let i = (app(ref).copy() as? NSImage) ?? NSImage()
        i.size = NSSize(width: 16, height: 16)
        menuApps[ref.id] = i
        return i
    }

    /// The icon Finder shows for a file with this extension, drawn once into a bitmap.
    /// Some type icons come back blank (lazily loaded or missing artwork); those get a plain text icon.
    func file(uti: String?, ext: String) -> NSImage {
        let key = "ext:\(ext)|\(uti ?? "")"
        if let i = files[key] { return i }
        let type = uti.flatMap { UTType($0) } ?? (ext.isEmpty ? .data : UTType(filenameExtension: ext)) ?? .data
        var candidates: [NSImage] = []
        if let probe = try? Probes.url(for: ext) { candidates.append(NSWorkspace.shared.icon(forFile: probe.path)) }
        candidates.append(NSWorkspace.shared.icon(for: type))
        candidates.append(NSWorkspace.shared.icon(for: type.conforms(to: .text) ? .plainText : .data))
        let image = candidates.lazy.compactMap { Self.rendered($0) }.first ?? candidates.last!
        files[key] = image
        return image
    }

    /// Draws `image` at 64 px and returns the bitmap, or nil if almost nothing was drawn.
    private static func rendered(_ image: NSImage) -> NSImage? {
        let px = 64
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()

        var visible = 0
        for y in stride(from: 0, to: px, by: 2) {
            for x in stride(from: 0, to: px, by: 2) where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 {
                visible += 1
            }
        }
        guard visible > (px / 2) * (px / 2) / 10 else { return nil }  // under 10% covered: treat as blank
        let out = NSImage(size: NSSize(width: 32, height: 32))
        out.addRepresentation(rep)
        return out
    }
}
