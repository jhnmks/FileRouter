import AppKit
import FileRouterCore
import FileRouterPlatform

/// Review, apply, undo, recovery, uninstall, history and the Finder service. Long work runs in the
/// engine off the main thread; `stage` drives the sheet.
extension AppModel {
    // MARK: Long work

    /// The one way to run long work (review 2, B7): shows progress in the sheet, runs `work` off
    /// the main thread, then calls `done`, or shows the error. `failed` may handle an error itself
    /// (return true); otherwise the window reloads and the error is shown.
    func perform<T: Sendable>(
        _ start: String,
        _ work: @escaping @Sendable (Engine, @escaping @Sendable (String) -> Void) async throws -> T,
        done: @escaping @MainActor (T) -> Void,
        failed: (@MainActor (Error) -> Bool)? = nil
    ) {
        stage = .working
        flow = .changes
        progress = start
        let engine = engine
        let report: @Sendable (String) -> Void = { message in
            Task { @MainActor in AppModel.current?.progress = message }
        }
        Task {
            let result = await Task.detached { () -> Result<T, Error> in
                do { return .success(try await work(engine, report)) } catch { return .failure(error) }
            }.value
            switch result {
            case .success(let value):
                done(value)
            case .failure(let error):
                if failed?(error) == true { return }
                // Reload after a failure too, so the window matches what's on disk.
                loadConfig()
                stage = .failed(plainDescription(error))
                refresh()
            }
        }
    }

    // MARK: Apply and undo

    func beginApply() {
        if let pending { return showRecovery(pending) }
        if let why = blocker() { return report(why) }
        showReview()
    }

    private func showReview() {
        reviewNotice = quickStash != nil && quickStash?.edits != saved
            ? "Only this change is applied. Your other unapplied changes stay in the window." : nil
        recompute()
        stage = .review
        flow = .changes
    }

    /// An unfinished change comes first: show it with Finish and Undo (review 2, H1).
    private func showRecovery(_ record: JournalRecord) {
        guard canAct else { return }
        if flow != nil, case .recovery = stage {} else if flow != nil { return report("Close the open window in FileRouter first.") }
        reviewNotice = "Finish or undo this change first. Then try again."
        stage = .recovery(record)
        flow = .changes
    }

    func confirmApply() {
        guard !isBusy, let approved = lastPlan else { return }
        let config = draft
        let stash = quickStash
        perform("Starting…") { engine, report in
            try engine.apply(config, approved: approved, progress: report)
        } done: { result in
            self.stage = .applied(result)
            self.draftBeforeReset = nil
            self.quickStash = nil
            self.refresh {
                self.saved = config
                // After a Finder choice, the window's own edits come back with that choice added.
                if let stash {
                    var edits = stash.edits
                    stash.change(&edits)
                    self.draft = edits
                    self.buildGroups()
                }
            }
        } failed: { error in
            guard case EngineError.changedSinceReview = error else { return false }
            // Show the new list instead of applying something the user didn't see.
            self.loadConfigKeepingDraft()
            self.recompute()
            self.reviewNotice = "Your settings changed since this list was shown. Here is the new list."
            self.stage = .review
            self.refresh()
            return true
        }
    }

    /// Reloads the saved config but keeps unapplied edits in the window.
    func loadConfigKeepingDraft() {
        let edits = draft
        loadConfig()
        if configProblem == nil { draft = edits }
        buildGroups()
    }

    /// Finishes an apply or undo that stopped midway.
    func finishPending() {
        guard !isBusy else { return }
        perform("Finishing…") { engine, report in
            try engine.finishPending(progress: report)
        } done: { result in
            self.reviewNotice = nil
            self.refresh { self.loadConfig() }
            switch result {
            case .applied(let r): self.stage = .applied(r)
            case .undone(let r): self.stage = .undone(r)
            case nil: self.flow = nil
            }
        }
    }

    /// Fallback for declared types the direct write didn't change: macOS's own API, which asks the
    /// user once per type. Runs through the engine (lock, snapshot, undo record).
    func askMacOS(_ failures: [Verification]) {
        guard !isBusy else { return }
        var wanted: [HandlerKey: String] = [:]
        for v in failures where Engine.canAskMacOS(v.key) {
            if let app = v.expected { wanted[v.key] = app }
        }
        guard !wanted.isEmpty else { return }
        let asked = wanted
        perform("Asking macOS…") { engine, report in
            try await engine.askMacOS(asked, progress: report)
        } done: { results in
            self.stage = .asked(results)
            self.refresh()
        }
    }

    /// Unapplied edits in the window would be lost. Returns true if it's fine to go on, and then
    /// really discards them (review 2, M15).
    func confirmDiscardingEdits(_ action: String) -> Bool {
        let edits = draftBeforeReset ?? draft
        guard edits != saved else { return true }
        let confirm = NSAlert()
        confirm.messageText = "Discard Your Unapplied Changes?"
        confirm.informativeText = "\(action) replaces the choices you haven't applied yet."
        confirm.addButton(withTitle: "Discard Changes")
        confirm.addButton(withTitle: "Cancel")
        guard confirm.runModal() == .alertFirstButtonReturn else { return false }
        draft = saved
        draftBeforeReset = nil
        buildGroups()
        recompute()
        return true
    }

    func beginUndo() {
        if let why = blocker(needsSettings: false, allowUnfinished: true) { return report(why) }
        guard confirmDiscardingEdits("Undo") else { return }
        let engine = engine
        Task {
            let result = await Task.detached { Result { try engine.undoPreview() } }.value
            // Another flow may have started while the preview loaded (review 2, M15).
            if let why = blocker(needsSettings: false, allowUnfinished: true) { return report(why) }
            switch result {
            case .success(let preview?):
                stage = .undoReview(preview)
                flow = .changes
            case .success(nil):
                alert = "There's nothing to undo."
            case .failure(let error):
                alert = plainDescription(error)
            }
        }
    }

    /// `recordID` is the record the sheet showed; a newer one makes the engine refuse.
    func confirmUndo(recordID: UUID) {
        guard !isBusy else { return }
        perform("Starting…") { engine, report in
            try engine.undo(recordID: recordID, progress: report)
        } done: { result in
            self.reviewNotice = nil
            self.stage = .undone(result)
            self.refresh { self.loadConfig() }
        }
    }

    func closeFlow() {
        if case .review = stage {
            if let stash = quickStash {
                draft = stash.edits
                buildGroups()
                recompute()
            } else if let before = draftBeforeReset {
                draft = before
                recompute()
            }
        }
        quickStash = nil
        draftBeforeReset = nil
        reviewNotice = nil
        flow = nil
    }

    /// The sheet went away (button, Escape or click outside): same as Cancel, and after an
    /// uninstall FileRouter quits (review 2, M14).
    func sheetDismissed() {
        if isUninstalled {
            NSApp.terminate(nil)
            return
        }
        if quickStash != nil || draftBeforeReset != nil { closeFlow() }
    }

    // MARK: Uninstall

    /// Safety rule 9: every type FileRouter manages goes back first; only then is the app removed.
    /// Doesn't need the settings file (review 2, M1).
    func beginUninstall() {
        if let pending { return showRecovery(pending) }
        if let why = blocker(needsSettings: false) { return report(why) }
        guard confirmDiscardingEdits("Uninstalling") else { return }
        let engine = engine
        Task {
            let result = await Task.detached { Result { try engine.planRelease() } }.value
            if let why = blocker(needsSettings: false) { return report(why) }
            switch result {
            case .success(let plan):
                let rows = plan.changes.map {
                    row(for: $0, extensions: plan.extensions(for: $0.key), isRelease: true, viaHelper: false, config: saved)
                }
                uninstallDeletesData = false
                stage = .uninstallReview(plan, rows)
                flow = .changes
            case .failure(let error):
                report(plainDescription(error))
            }
        }
    }

    func confirmUninstall(_ plan: ReleasePlan) {
        guard !isBusy else { return }
        let deleteData = uninstallDeletesData
        perform("Putting your file types back…") { engine, report in
            try engine.prepareUninstall(approved: plan, deleteData: deleteData, progress: report)
        } done: { result in
            self.isUninstalled = true
            if deleteData {
                // The "guide already shown" preference goes too (review 2, L19).
                UserDefaults.standard.removePersistentDomain(forName: Identity.appBundleID)
            }
            Task { await self.finishUninstall(result) }
        } failed: { error in
            if case EngineError.changedSinceReview = error {
                self.stage = .failed("Your settings changed while the list was open. Nothing was removed. Choose Uninstall again to see the new list.")
            } else {
                self.stage = .failed(plainDescription(error) + " FileRouter was not removed.")
            }
            self.refresh()
            return true
        }
    }

    private func finishUninstall(_ result: Engine.UninstallReport) async {
        var parts: [String] = []
        let count = result.released.count
        parts.append(count == 0
            ? "FileRouter didn't manage any file types."
            : "\(count) file type\(count == 1 ? " is" : "s are") back to how \(count == 1 ? "it was" : "they were") before FileRouter.")
        if !result.skipped.isEmpty {
            parts.append("\(result.skipped.count) that other apps changed since \(result.skipped.count == 1 ? "was" : "were") left as \(result.skipped.count == 1 ? "it is" : "they are").")
        }
        if !result.notes.isEmpty {
            parts.append("macOS now opens \(result.notes.count == 1 ? "one of them" : "some of them") in a different app than before FileRouter, for example because that app was deleted.")
        }
        if let kept = result.keptConfig {
            parts.append("Your settings file is kept at \(kept.path), so reinstalling shows your choices again.")
        }
        if let linked = result.linkedConfig {
            parts.append("Your settings file at \(linked.path) was left where it is; only the link to it was removed.")
        }
        var trashed = false
        do {
            try await NSWorkspace.shared.recycle([Bundle.main.bundleURL])
            trashed = true
            parts.append("FileRouter has been moved to the Trash.")
        } catch {
            parts.append("FileRouter couldn't move itself to the Trash (\(error.localizedDescription)). Drag it to the Trash to finish.")
        }
        let casks = ["/opt/homebrew/Caskroom/filerouter", "/usr/local/Caskroom/filerouter"]
        if casks.contains(where: { FileManager.default.fileExists(atPath: $0) }) {
            parts.append("You installed FileRouter with Homebrew, so also run: brew uninstall --cask filerouter")
        }
        stage = .uninstalled(parts.joined(separator: " "), trashed: trashed)
    }

    // MARK: History

    func showHistory() {
        if let why = blocker(needsSettings: false, allowUnfinished: true) { return report(why) }
        loadHistory()
        flow = .history
    }

    func loadHistory() {
        let engine = engine
        historyState = .loading
        Task {
            let result = await Task.detached { () -> (Result<[JournalRecord], Error>, [SnapshotInfo]) in
                let store = SnapshotStore(paths: engine.paths)
                let snaps = ((try? store.list()) ?? []).map { id -> SnapshotInfo in
                    let s = try? store.load(id)
                    return SnapshotInfo(id: id, date: s?.createdAt, note: s?.note ?? "", entries: s?.entries.count ?? 0)
                }
                return (Result { try engine.history() }, snaps)
            }.value
            switch result.0 {
            case .success(let records):
                history = records
                historyState = .loaded
            case .failure(let error):
                history = []
                historyState = .failed(plainDescription(error))
            }
            snapshots = result.1
        }
    }

    /// Reverses `record` and every newer change that isn't undone yet. The History rows already show
    /// what each change did, so this only asks for confirmation.
    func beginUndoBack(to record: JournalRecord) {
        if let why = blocker(from: .history, needsSettings: false, allowUnfinished: true) { return report(why) }
        let engine = engine
        Task {
            // Read off the main thread (review 2, B12).
            let result = await Task.detached { Result { try engine.recordsToUndo(backTo: record.id) } }.value
            let records: [JournalRecord]
            switch result {
            case .success(let r): records = r
            case .failure(let error): return report(plainDescription(error))
            }
            guard !records.isEmpty else { return report("That change is already undone.") }
            guard confirmDiscardingEdits("Undo") else { return }
            let types = Set(records.flatMap { $0.changes.map(\.key) }).count
            let when = record.date.formatted(date: .abbreviated, time: .shortened)
            let confirm = NSAlert()
            confirm.messageText = records.count == 1
                ? "Undo the change from \(when)?" : "Undo \(records.count) changes, back to \(when)?"
            confirm.informativeText = (types == 0 ? "Only your choices go back." : "\(types) file type\(types == 1 ? "" : "s") go back to how they were before.")
                + " Types other apps changed since are left alone. A snapshot is saved first."
            confirm.addButton(withTitle: records.count == 1 ? "Undo" : "Undo \(records.count) Changes")
            confirm.addButton(withTitle: "Cancel")
            guard confirm.runModal() == .alertFirstButtonReturn else { return }
            confirmUndoBack(records)
        }
    }

    func confirmUndoBack(_ records: [JournalRecord]) {
        guard !isBusy, let target = records.last else { return }
        let shown = records.map(\.id)
        perform("Starting…") { engine, report in
            try engine.undoBack(to: target.id, shown: shown, progress: report)
        } done: { result in
            self.stage = .undone(result)
            self.refresh { self.loadConfig() }
        }
    }

    /// One line for a record in the history: what kind of change, and how big (review 2, L9).
    func historyTitle(_ r: JournalRecord) -> String {
        let kind: String
        switch r.note {
        case "apply": kind = "Apply"
        case JournalRecord.uninstallNote: kind = "Uninstall: every type put back"
        case "ask macOS": kind = "Ask macOS"
        default:
            let prefix = "restore "
            kind = r.note.hasPrefix(prefix) ? "Restore snapshot " + r.note.dropFirst(prefix.count) : r.note
        }
        let types = r.changes.count
        let typesText = "\(types) file type\(types == 1 ? "" : "s")"
        // Same choices in different formatting don't count.
        let before = r.configBefore.flatMap { try? ConfigStore.decode($0) }
        let after = r.configAfter.flatMap { try? ConfigStore.decode($0) }
        let choices = after != nil && before != after
        if types > 0 && choices { return "\(kind) · \(typesText) and your choices" }
        if types > 0 { return "\(kind) · \(typesText)" }
        if choices { return "\(kind) · your choices only" }
        return kind
    }

    // MARK: Finder service

    /// Finder › Services › "Always Open This Kind With…" on `urls`. Returns an error for the
    /// service to hand back to Finder, so nothing blocks inside the service call (review 2, L17).
    func quickChoose(_ urls: [URL]) -> String? {
        guard let url = urls.first else { return "No file was selected." }
        if isBusy { return "FileRouter is applying a change. Try again in a moment." }
        NSApp.activate()
        Task {
            // If the service just started FileRouter, wait for the settings (review 2, M5).
            for _ in 0..<40 where isLoading || inputs == nil {
                if configProblem != nil { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            // Never on top of another sheet, a broken settings file or an unfinished change
            // (review 2, H7, M3). The window shows the repair options for a broken file.
            if let why = blocker() {
                alert = "FileRouter can't set this now. " + why
                return
            }
            let config = saved
            let target = await Task.detached { Self.makeQuickTarget(url, others: Array(urls.dropFirst()), config: config) }.value
            if let why = blocker() {
                alert = "FileRouter can't set this now. " + why
                return
            }
            flow = .quickChoose(target)
        }
        return nil
    }

    nonisolated static func makeQuickTarget(_ url: URL, others: [URL], config: RouterConfig) -> QuickTarget {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .contentTypeKey])
        let isFolder = values?.isDirectory == true && values?.isPackage != true
        let ext = url.pathExtension.lowercased()
        var refusal: String?
        var groupID: String?
        if isFolder {
            refusal = "FileRouter sets apps for kinds of files, not folders."
        } else if values?.contentType?.conforms(to: .unixExecutable) == true, ext.isEmpty {
            refusal = "This is a program. FileRouter leaves programs alone, so they keep running in Terminal."
        } else if ext.isEmpty {
            groupID = Catalog.noExtensionID
        } else if let why = TypeGuard.reason(forExtension: ext) {
            refusal = why
        } else {
            groupID = Catalog.groups.first { !$0.isNoExtension && config.extensions(of: $0).contains(ext) }?.id
                ?? Linking.otherCategory(sharing: ext, adding: "", in: config, keyFor: TypeResolver.key(for:))?.group.id
        }
        if let groupID, Catalog.group(groupID)?.isReadOnly == true {
            refusal = "Disk images and installers stay with the apps macOS chooses."
        }
        let otherKinds = Array(Set(others.map { $0.pathExtension.lowercased() }).subtracting([ext])).sorted()
        let route = Catalog.smartRoutes[ext]
        let isVideo = route != nil && FileHead.read(url).map(Sniffer.isMPEGTransportStream) == true
        var apps: [FinderChoice.Scope: [AppRef]] = [:]
        if refusal == nil {
            if let route {
                let code = Catalog.group(route.textGroup).map(config.extensions(of:)) ?? [ext]
                let video = Catalog.group(route.videoGroup).map(config.extensions(of:)) ?? [ext]
                apps[.typescript] = AppDirectory.candidates(forExtensions: code)
                apps[.video] = AppDirectory.candidates(forExtensions: video)
                apps[.everyFile] = AppDirectory.candidates(forExtensions: [ext])
            } else {
                apps[.kind] = AppDirectory.candidates(forExtensions: [ext])
            }
        }
        return QuickTarget(
            url: url, ext: ext, groupID: groupID, refusal: refusal, otherKinds: otherKinds, isVideo: isVideo,
            isRouted: route.map { config.groups[$0.textGroup] != nil && config.overrides[ext] == nil } ?? false,
            apps: apps, current: LaunchServicesControl.defaultAppBundleID(forFile: url))
    }

    /// The Finder choice, added to `config`.
    nonisolated static func applyQuick(
        _ c: inout RouterConfig, _ target: QuickTarget, app: String, scope: FinderChoice.Scope, addTo: String?
    ) {
        FinderChoice.apply(
            &c, ext: target.ext, groupID: target.groupID, addTo: addTo, app: app, scope: scope,
            keyFor: TypeResolver.key(for:))
    }

    /// Plans from the *saved* choices plus this one, so the review shows only this change and
    /// Cancel drops it. The window's own edits are kept aside (review 2, M4).
    func confirmQuickChoose(_ target: QuickTarget, app: String, scope: FinderChoice.Scope, addTo groupID: String?) {
        guard !isBusy, case .quickChoose(let open) = flow, open.id == target.id else { return }
        var config = saved
        Self.applyQuick(&config, target, app: app, scope: scope, addTo: groupID)
        quickStash = QuickStash(edits: draftBeforeReset ?? draft) { c in
            Self.applyQuick(&c, target, app: app, scope: scope, addTo: groupID)
        }
        draftBeforeReset = nil
        draft = config
        buildGroups()
        if let group = target.groupID ?? groupID, !target.ext.isEmpty, scope == .kind || scope == .everyFile {
            selection = group
        }
        showReview()
    }
}
