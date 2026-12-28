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
    let key: HandlerKey
    let extensions: [String]
    let label: String
    let uti: String?
    let ext: String
    /// Bundle ID opening it now (nil = nothing / macOS default).
    let from: String?
    /// Bundle ID afterwards (nil = back to macOS default).
    let to: String?
    let viaHelper: Bool
    let kind: ChangeSummary.Kind
    let warnings: [String]
    var isRelease: Bool { kind == .release }
    /// Already opens in the chosen app; the change only saves it so other apps can't take it over.
    var isLockIn: Bool { kind == .lockIn }
}

/// One snapshot for the History sheet: when it was taken, why, and how many entries it holds.
struct SnapshotInfo: Identifiable {
    let id: String
    let date: Date?
    let note: String
    let entries: Int
    var isInitial: Bool { id == SnapshotStore.initialID }
}

/// A file picked in Finder: its extension, the category it's in (if any), and why it can't be set.
struct QuickTarget {
    let url: URL
    let ext: String
    let groupID: String?
    let refusal: String?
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
    case history
    case quickChoose

    var id: String {
        switch self {
        case .changes: "changes"
        case .addExtension(let g): "add-\(g)"
        case .guide: "guide"
        case .history: "history"
        case .quickChoose: "quick"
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
    /// An apply or undo stopped midway (quit, crash, failed restart). Offer to finish or undo it.
    case recovery(JournalRecord)
    case asked([Engine.AskResult])
    /// Uninstall: review what goes back before FileRouter removes itself.
    case uninstallReview
    /// Uninstall finished; the app is in the Trash and quits when the sheet closes.
    case uninstalled(String)
}

@MainActor
@Observable
final class AppModel {
    private(set) var groups: [GroupItem] = []
    var draft = RouterConfig()
    var saved = RouterConfig()
    private(set) var actual: [String: String] = [:]
    private(set) var candidates: [String: [AppRef]] = [:]
    private(set) var extraApps: [AppRef] = []
    private(set) var changes: [ChangeRow] = []
    private(set) var planError: String?
    /// The settings file can't be read or has a mistake. While set, nothing can be planned or applied.
    private(set) var configProblem: String?
    /// Entries in the settings file that were ignored (uppercase fixed silently; invalid ones listed here).
    private(set) var configIssues: [String] = []
    private(set) var isLoading = true
    private(set) var canUndo = false
    private(set) var helperStatus: HelperStatus?
    var stage: Stage = .review
    var progress = ""
    var search = "" {
        didSet { keepSelectionVisible() }
    }
    /// Category shown in the detail pane.
    var selection: String? = Catalog.groups.first?.id
    var flow: Flow?
    var alert: String?

    /// Shown above the review when it had to be refreshed (settings changed since it was shown).
    var reviewNotice: String?
    /// Types FileRouter would release but another app changed since; left alone.
    private(set) var skippedReleases: [HandlerKey] = []
    /// Types whose chosen app isn't installed; left as they are.
    private(set) var missingApps: [HandlerKey: String] = [:]
    /// Shared status logic (Core), rebuilt when choices or what macOS reports change.
    private(set) var statusContext: StatusContext?
    /// The choices before Stop Managing All, put back if the review is cancelled.
    @ObservationIgnored var draftBeforeReset: RouterConfig?
    /// What the review sheet showed. Apply passes it on, so what runs is what was approved.
    @ObservationIgnored var lastPlan: PlannedApply?
    /// What a plan reads from disk, loaded in the background by `refresh` (audit M14).
    @ObservationIgnored private var inputs: Engine.Inputs?

    @ObservationIgnored let icons = IconCache()
    @ObservationIgnored let engine: Engine
    @ObservationIgnored private var appCache: [String: AppRef?] = [:]

    /// For the app delegate: quitting is refused while an apply or undo is running.
    nonisolated(unsafe) static weak var current: AppModel?

    var isBusy: Bool {
        if case .working = stage { return true }
        return false
    }

    /// FileRouter should live in Applications: macOS remembers the helper's location, and a copy
    /// in a build folder or a download can move or disappear.
    var locationWarning: String? {
        let path = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/") { return nil }
        if !Engine.isLastingLocation(Bundle.main.bundleURL) {
            return "FileRouter is running from a temporary location. Move it to your Applications folder and open it from there."
        }
        return "FileRouter isn't in your Applications folder. Move it there before setting up files without an extension, or that setting may stop working when this copy moves."
    }

    init() {
        let helpers = Bundle.main.bundleURL.appending(path: "Contents/Helpers")
        let cli = helpers.appending(path: "filerouter")
        let helper = helpers.appending(path: "FileRouter Helper.app")
        let hasCLI = FileManager.default.isExecutableFile(atPath: cli.path)
        let hasHelper = FileManager.default.fileExists(atPath: helper.path)
        engine = Engine(
            helperAppURL: hasHelper ? helper : nil,
            resolver: hasCLI ? Resolvers.child(executable: cli) : Resolvers.inProcess)
        Self.current = self
        loadConfig()
        repairHelperIfMoved()
        refresh()
        if let pending = try? engine.pendingRecord() {
            stage = .recovery(pending)
            flow = .changes
        } else if !UserDefaults.standard.bool(forKey: Self.guideShownKey) {
            // Show the guide once, the first time FileRouter opens.
            UserDefaults.standard.set(true, forKey: Self.guideShownKey)
            flow = .guide
        }
    }

    private static let guideShownKey = "didShowGuide"

    /// The file picked with Finder's "Always Open This Kind With…".
    var quickTarget: QuickTarget?

    /// The History sheet: every record newest first, and the snapshot names.
    var history: [JournalRecord] = []
    var snapshots: [SnapshotInfo] = []

    /// Uninstall review: the release plan and its rows, and whether to delete settings and history.
    @ObservationIgnored var uninstallPlan: PlannedApply?
    var uninstallRows: [ChangeRow] = []
    var uninstallDeletesData = false

    /// Shown once after FileRouter re-registered its helper because the app was moved.
    private(set) var helperNotice: String?

    func dismissHelperNotice() { helperNotice = nil }

    /// If FileRouter was moved, point macOS at the helper inside this copy (roadmap task 1).
    private func repairHelperIfMoved() {
        let engine = engine
        Task {
            let result = await Task.detached { engine.repairHelperIfMoved() }.value
            switch result {
            case .notNeeded: return
            case .reregistered(let previous):
                let gone = previous.map { !FileManager.default.fileExists(atPath: $0.path) } ?? true
                helperNotice = gone
                    ? "FileRouter was moved, so it set up its helper again here. Files without an extension keep working."
                    : "FileRouter now uses the helper in this copy. Another copy is still at \(previous!.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path); you can delete it."
            case .failed(let why):
                helperNotice = "Files without an extension may not open: \(why)"
            }
            refresh()
        }
    }

    func showGuide() {
        guard !isBusy else { return }
        flow = .guide
    }

    // MARK: Derived state

    var hasPendingWork: Bool { configProblem == nil && (!changes.isEmpty || draft != saved) }
    var switchingChanges: [ChangeRow] { changes.filter { $0.kind == .switchApp } }
    var lockInChanges: [ChangeRow] { changes.filter { $0.kind == .lockIn } }
    var releaseChanges: [ChangeRow] { changes.filter { $0.kind == .release } }

    /// Plain reasons for "Not Set" choices that change nothing in macOS right now.
    var quietChoiceNotes: [String] {
        let newlyExcluded = draft.excluded.subtracting(saved.excluded)
        let releasing = Set(releaseChanges.flatMap { row in row.extensions })
        let quiet = newlyExcluded.filter { !releasing.contains($0) }.sorted()
        let noApp = quiet.filter { actual[$0] == nil }
        let withApp = quiet.filter { actual[$0] != nil }
        var notes: [String] = []
        if !noApp.isEmpty {
            let list = noApp.map { ".\($0)" }.joined(separator: " ")
            notes.append("\(list) \(noApp.count == 1 ? "is" : "are") left to macOS. No app opens \(noApp.count == 1 ? "it" : "them") today, so nothing changes now.")
        }
        if !withApp.isEmpty {
            let list = withApp.map { ".\($0)" }.joined(separator: " ")
            notes.append("\(list) \(withApp.count == 1 ? "is" : "are") left to macOS, which keeps opening \(withApp.count == 1 ? "it" : "them") in the app it uses now.")
        }
        return notes
    }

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

    /// Status of one extension ("" = files without an extension), from the same logic as the plan.
    func status(ext: String) -> ExtensionStatus {
        statusContext?.status(of: ext) ?? .unmanaged(now: actual[ext])
    }

    struct Health {
        var drift: [String] = []
        var pending: [String] = []
        var releasing: [String] = []
        var missing: [String] = []
    }

    /// How many extensions in a category wait for apply, were taken over, or have a missing app.
    func health(_ item: GroupItem) -> Health {
        var h = Health()
        guard !actual.isEmpty else { return h }
        let exts = item.group.isNoExtension ? [""] : item.formats.map(\.ext)
        for ext in exts {
            switch status(ext: ext) {
            case .drift: h.drift.append(ext)
            case .pending: h.pending.append(ext)
            case .releasing: h.releasing.append(ext)
            case .appMissing: h.missing.append(ext)
            case .matches, .unmanaged: break
            }
        }
        return h
    }

    /// Drift the next apply would actually fix (a Fix button that changes nothing is worse than none).
    func fixable(_ exts: [String]) -> Bool {
        let keys = Set(exts.compactMap { TypeResolver.key(for: $0) })
        return changes.contains { row in keys.contains(row.key) }
    }

    /// Where the helper sends files of these extensions: the Source Code app for .ts, the chosen
    /// editor for files without an extension.
    func helperTarget(for exts: [String]) -> String? {
        if let route = exts.lazy.compactMap({ Catalog.smartRoutes[$0] }).first { return draft.groups[route.textGroup] }
        return draft.helperEditor
    }

    /// Other extensions that always change together with this one (one macOS type).
    func linked(_ ext: String) -> [String] {
        Linking.siblings(of: ext, in: draft, keyFor: TypeResolver.key(for:))
    }

    /// Second line in the sidebar: the chosen app.
    func sidebarSubtitle(_ item: GroupItem) -> String {
        if item.group.isReadOnly { return "View only" }
        guard let id = draft.groups[item.id] else { return "Not set" }
        return name(for: id)
    }

    /// Small note after the status: "own app" when the extension doesn't follow its category.
    func formatNotes(_ f: FormatItem) -> String? {
        var parts: [String] = []
        if draft.excluded.contains(f.ext) { parts.append("not set, macOS decides") }
        else if draft.overrides[f.ext] != nil { parts.append("own app") }
        if let route = Catalog.smartRoutes[f.ext], draft.overrides[f.ext] == nil, !draft.excluded.contains(f.ext),
            draft.groups[route.textGroup] != nil
        {
            let video = draft.groups[route.videoGroup].map { name(for: $0) } ?? "macOS's video app"
            parts.append("checked per file: video goes to \(video)")
        }
        let siblings = linked(f.ext)
        if !siblings.isEmpty { parts.append("linked with " + siblings.map { ".\($0)" }.joined(separator: " ")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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
        guard !isBusy else { return }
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

    /// Linked extensions (one macOS type) always change together (owner decision D2).
    func setFormat(_ ext: String, _ choice: AppChoice) {
        let all = [ext] + linked(ext)
        func apply(_ id: String?, excluded: Bool) {
            for e in all {
                draft.overrides[e] = id
                if excluded { draft.excluded.insert(e) } else { draft.excluded.remove(e) }
            }
        }
        switch choice {
        case .app(let id): apply(id, excluded: false)
        case .inherit: apply(nil, excluded: false)
        case .unset: apply(nil, excluded: true)
        case .other:
            pickOtherApp { [weak self] id in
                guard let self else { return }
                for e in all {
                    self.draft.overrides[e] = id
                    self.draft.excluded.remove(e)
                }
                self.recompute()
            }
            return
        }
        recompute()
    }

    func inheritLabel(for group: TypeGroup) -> String {
        guard let id = draft.groups[group.id] else { return "Same as Category (Not Set)" }
        return "Same as Category (\(name(for: id)))"
    }

    func setBinaryAction(_ action: BinaryAction) {
        draft.binaryAction = action
        recompute()
    }

    func addExtension(_ ext: String, to groupID: String) {
        draft.custom[groupID, default: []].append(ext)
        buildGroups()
        selection = groupID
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
        guard !isBusy else { return }
        draft = saved
        buildGroups()
        recompute()
    }

    /// Every type FileRouter manages goes back to how it was before FileRouter (types other apps
    /// changed since are left alone). Cancelling the review puts the choices back.
    func stopManagingAll() {
        guard !isBusy else { return }
        draftBeforeReset = draft
        draft.groups = [:]
        draft.overrides = [:]
        draft.excluded = []
        recompute()
        if hasPendingWork {
            beginApply()
        } else {
            draft = draftBeforeReset ?? draft
            draftBeforeReset = nil
            recompute()
            alert = "FileRouter doesn't manage any file types right now."
        }
    }

    private func pickOtherApp(_ done: @escaping (String) -> Void) {
        // Run after the menu closes; a modal panel from inside a menu action misbehaves.
        Task { @MainActor in
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.prompt = "Choose"
            panel.message = "Choose the app to open these files with."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            guard let ref = AppDirectory.app(at: url) else {
                report("\(url.deletingPathExtension().lastPathComponent) can't be used: it has no bundle identifier, so macOS can't remember it as a default app.")
                return
            }
            guard ref.id != Identity.helperBundleID, ref.id != Identity.appBundleID else {
                alert = "FileRouter can't open files itself. Choose an editor or viewer."
                return
            }
            if !extraApps.contains(where: { $0.id == ref.id }) { extraApps.append(ref) }
            done(ref.bundleID)
        }
    }

    // MARK: Loading

    /// A broken file is never replaced with defaults: planning and Apply stay blocked until it's fixed.
    func loadConfig() {
        do {
            saved = try ConfigStore(paths: engine.paths).load()
            configProblem = nil
            configIssues = saved.normalized().issues
        } catch {
            configProblem = Self.friendly(error)
            configIssues = []
            saved = RouterConfig()
        }
        draft = saved
        buildGroups()
    }

    func retryConfig() {
        loadConfig()
        recompute()
    }

    /// Moves the broken file to a backup and starts with empty settings.
    func startOverConfig() {
        let confirm = NSAlert()
        confirm.messageText = "Start Over With New Settings?"
        confirm.informativeText = "Your current settings file is moved to a backup folder, and FileRouter starts with nothing chosen. Your file types are not changed until you apply."
        confirm.addButton(withTitle: "Start Over")
        confirm.addButton(withTitle: "Cancel")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        do {
            let backup = try ConfigStore(paths: engine.paths).backupAndRemove()
            alert = "Your old settings file was saved to \(backup.path)."
        } catch {
            alert = "Couldn't move the settings file: \(error.localizedDescription)"
            return
        }
        retryConfig()
    }

    /// Validates an extension typed into Add Extension, including what macOS says its type is.
    func checkExtension(_ raw: String) -> Catalog.ExtensionCheck {
        let check = Catalog.check(raw, config: draft)
        guard case .ok(let ext) = check else { return check }
        if let why = TypeGuard.reason(forExtension: ext) { return .forbidden(why) }
        // One macOS type can only open in one app, so it can't sit in two categories (audit H6).
        if let groupID = addingTo,
            let other = Linking.otherCategory(sharing: ext, adding: groupID, in: draft, keyFor: TypeResolver.key(for:))
        {
            return .forbidden("macOS treats .\(ext) as the same type as .\(other.ext) in \(other.group.title), so they always open in the same app. Add it there instead.")
        }
        return check
    }

    /// The category Add Extension is open for.
    var addingTo: String? {
        if case .addExtension(let id) = flow { return id }
        return nil
    }

    func buildGroups() {
        groups = Catalog.groups.map { g in
            let formats = g.isNoExtension ? [] : draft.extensions(of: g).map {
                FormatItem(ext: $0, resolved: TypeResolver.resolve($0), isCustom: !g.extensions.contains($0))
            }
            return GroupItem(group: g, formats: formats)
        }
    }

    /// Picks up edits made to the settings file outside the window (dotfiles, command line).
    /// Unapplied edits in the window are kept; if the file changed underneath them, the user is told.
    func reloadConfigFromDisk() {
        // While an apply's results are on their way, the file is already new and `saved` not yet.
        guard !isBusy, pendingUpdates.isEmpty else { return }
        let store = ConfigStore(paths: engine.paths)
        let onDisk: RouterConfig?
        do { onDisk = try store.load() } catch {
            if configProblem == nil { loadConfig(); recompute() }
            return
        }
        guard onDisk != saved || configProblem != nil else { return }
        if draft == saved {
            loadConfig()
        } else {
            loadConfigKeepingDraft()
            alert = "Your settings file was changed outside FileRouter. Your unapplied edits are kept; review them before applying."
        }
        recompute()
    }

    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var recheckTask: Task<Void, Never>?
    @ObservationIgnored private var refreshGeneration = 0
    /// Updates to run together with the next results (for example the newly saved choices after an
    /// apply), so saved choices and what macOS reports always change at the same moment.
    @ObservationIgnored private var pendingUpdates: [@MainActor () -> Void] = []

    /// Reads what macOS does now. Only the newest refresh's results are used.
    func refresh(then update: (@MainActor () -> Void)? = nil) {
        if update == nil && isBusy { return }
        if let update { pendingUpdates.append(update) } else { reloadConfigFromDisk() }
        refreshTask?.cancel()
        recheckTask?.cancel()
        refreshGeneration += 1
        let generation = refreshGeneration
        isLoading = true
        let engine = engine
        let perGroup = groups.map { ($0.id, $0.group.isNoExtension ? [""] : $0.formats.map(\.ext)) }
        let exts = perGroup.flatMap(\.1)
        refreshTask = Task {
            let configs = [draft, saved]
            let result = await Task.detached {
                let actual = engine.actualApps(for: exts)
                var cands: [String: [AppRef]] = [:]
                for (id, e) in perGroup { cands[id] = AppDirectory.candidates(forExtensions: e) }
                let canUndo = ((try? engine.undoPreview()) ?? nil) != nil
                let inputs = Result { try engine.loadInputs(for: configs) }
                return (actual, cands, engine.helperStatus(), canUndo, inputs)
            }.value
            guard generation == refreshGeneration, !Task.isCancelled else { return }
            let updates = pendingUpdates
            pendingUpdates = []
            for u in updates { u() }
            actual = result.0
            candidates = result.1
            helperStatus = result.2
            canUndo = result.3
            switch result.4 {
            case .success(let loaded):
                inputs = loaded
            case .failure(let error):
                inputs = nil
                planError = Self.friendly(error)
            }
            appCache = [:]
            isLoading = false
            if !updates.isEmpty {
                // File icons follow the default app, so they change after an apply or undo.
                icons.clearFileIcons()
                buildGroups()
            }
            recompute()
            recheckFilesWithoutExtension(generation)
        }
    }

    /// Right after an install or lsd restart, LaunchServices can briefly answer with the fallback app
    /// for files without an extension. If FileRouter's entry is there but not used yet, ask again for
    /// a few seconds, without holding back the other results.
    private func recheckFilesWithoutExtension(_ generation: Int) {
        let engine = engine
        recheckTask = Task {
            let ours = await Task.detached {
                ((try? HandlerStore(paths: engine.paths).readFromDisk()) ?? [])
                    .contains { $0.key == Desired.noExtensionKey && $0.roleAll?.lowercased() == Identity.helperBundleID }
            }.value
            guard ours else { return }
            for _ in 0..<8 where actual[""] != Identity.helperBundleID {
                try? await Task.sleep(for: .milliseconds(500))
                guard generation == refreshGeneration, !Task.isCancelled else { return }
                let now = await Task.detached { engine.actualApps(for: [""])[""] }.value
                guard generation == refreshGeneration else { return }
                if let now, now != actual[""] {
                    actual[""] = now
                    recompute()
                }
            }
        }
    }

    func recompute() {
        guard configProblem == nil else {
            changes = []
            planError = nil
            return
        }
        do {
            guard let inputs else { return }
            let planned = try engine.plan(draft, inputs: inputs)
            lastPlan = planned
            skippedReleases = planned.skippedReleases
            missingApps = planned.frozen
            statusContext = StatusContext(
                draft: draft, saved: saved, actual: actual, helperBundleID: Identity.helperBundleID,
                missingApps: Set(planned.frozen.values), keyFor: TypeResolver.key(for:))
            configIssues = draft.normalized().issues + Linking.conflicts(in: draft, keyFor: TypeResolver.key(for:))
            changes = planned.changes.map { row(for: $0, planned) }
            planError = nil
        } catch {
            lastPlan = nil
            changes = []
            planError = Self.friendly(error)
        }
    }

    private func row(for change: Change, _ planned: PlannedApply) -> ChangeRow {
        let exts = planned.extensions(for: change.key)
        let summary = ChangeSummary.make(
            change, extensions: exts, actual: actual, isRelease: planned.isRelease(change.key),
            helperBundleID: Identity.helperBundleID, helperEditor: helperTarget(for: exts))
        let label = change.key == Desired.noExtensionKey
            ? "Files without extension"
            : (exts.isEmpty ? TypeResolver.label(for: change.key) : exts.map { "." + $0 }.joined(separator: "  "))
        var uti: String?
        if case .contentType(let id) = change.key { uti = id }
        let first = exts.first { actual[$0] != summary.to?.lowercased() } ?? exts.first ?? ""
        return ChangeRow(
            id: change.key.description, key: change.key, extensions: exts, label: label, uti: uti, ext: first,
            from: summary.from, to: summary.to,
            viaHelper: summary.kind != .release
                && planned.desired.handlers[change.key]?.caseInsensitiveCompare(Identity.helperBundleID) == .orderedSame,
            kind: summary.kind, warnings: exts.compactMap { Catalog.warnings[$0] })
    }

    /// Plain words for an error: FileRouter's own errors explain themselves; others use macOS's text.
    static func friendly(_ error: Error) -> String {
        switch error {
        case let e as EngineError: e.description
        case let e as ConfigError: e.description
        case let e as HandlerStoreError: e.description
        case let e as JournalError: e.description
        case let e as OwnershipError: e.description
        case let e as LockError: e.description
        case let e as SnapshotError: e.description
        case let e as LSDError: e.description
        default: error.localizedDescription
        }
    }

    /// SwiftUI alerts may not appear over an open sheet, so use an AppKit alert then (audit M16).
    func report(_ message: String) {
        if flow == nil {
            alert = message
        } else {
            let a = NSAlert()
            a.messageText = "FileRouter"
            a.informativeText = message
            a.addButton(withTitle: "OK")
            a.runModal()
        }
    }

}
