import AppKit
import FileRouterCore
import FileRouterPlatform

/// Review, apply, undo, recovery and Ask macOS. Long work runs in the engine off the main thread;
/// `stage` drives the sheet.
extension AppModel {
    // MARK: Apply and undo

    func beginApply() {
        guard !isBusy else { return }
        reviewNotice = nil
        recompute()
        stage = .review
        flow = .changes
    }

    func confirmApply() {
        guard !isBusy, let approved = lastPlan else { return }
        stage = .working
        progress = "Starting…"
        let engine = engine, config = draft
        let report: @Sendable (String) -> Void = { message in
            Task { @MainActor in AppModel.current?.progress = message }
        }
        Task {
            do {
                let result = try await Task.detached {
                    try engine.apply(config, approved: approved, progress: report)
                }.value
                stage = .applied(result)
                draftBeforeReset = nil
                refresh { self.saved = config }
                return
            } catch EngineError.changedSinceReview {
                // Show the new list instead of applying something the user didn't see.
                loadConfigKeepingDraft()
                recompute()
                reviewNotice = "Your settings changed since this list was shown. Here is the new list."
                stage = .review
            } catch {
                loadConfig()
                stage = .failed(Self.friendly(error))
            }
            refresh()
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
        stage = .working
        progress = "Finishing…"
        let engine = engine
        let report: @Sendable (String) -> Void = { message in
            Task { @MainActor in AppModel.current?.progress = message }
        }
        Task {
            do {
                let result = try await Task.detached { try engine.finishPending(progress: report) }.value
                refresh { self.loadConfig() }
                switch result {
                case .applied(let r): stage = .applied(r)
                case .undone(let r): stage = .undone(r)
                case nil: flow = nil
                }
                return
            } catch {
                loadConfig()
                stage = .failed(Self.friendly(error))
            }
            refresh()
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
        stage = .working
        progress = "Asking macOS…"
        let engine = engine
        let report: @Sendable (String) -> Void = { message in
            Task { @MainActor in AppModel.current?.progress = message }
        }
        Task {
            do {
                let results = try await engine.askMacOS(wanted, progress: report)
                stage = .asked(results)
            } catch {
                stage = .failed(Self.friendly(error))
            }
            refresh()
        }
    }

    /// Unapplied edits in the window would be lost. Returns true if it's fine to go on.
    func confirmDiscardingEdits(_ action: String) -> Bool {
        guard draft != saved else { return true }
        let confirm = NSAlert()
        confirm.messageText = "Discard Your Unapplied Changes?"
        confirm.informativeText = "\(action) replaces the choices you haven't applied yet."
        confirm.addButton(withTitle: "Discard Changes")
        confirm.addButton(withTitle: "Cancel")
        return confirm.runModal() == .alertFirstButtonReturn
    }

    func beginUndo() {
        guard !isBusy, confirmDiscardingEdits("Undo") else { return }
        let engine = engine
        Task {
            let result = await Task.detached { Result { try engine.undoPreview() } }.value
            switch result {
            case .success(let preview?):
                stage = .undoReview(preview)
                flow = .changes
            case .success(nil):
                alert = "There's nothing to undo."
            case .failure(let error):
                alert = Self.friendly(error)
            }
        }
    }

    /// `recordID` is the record the sheet showed; a newer one makes the engine refuse.
    func confirmUndo(recordID: UUID) {
        guard !isBusy else { return }
        stage = .working
        progress = "Starting…"
        let engine = engine
        let report: @Sendable (String) -> Void = { message in
            Task { @MainActor in AppModel.current?.progress = message }
        }
        Task {
            do {
                let result = try await Task.detached { try engine.undo(recordID: recordID, progress: report) }.value
                stage = .undone(result)
                refresh { self.loadConfig() }
                return
            } catch {
                // Reload after a failure too, so the window matches what's on disk.
                loadConfig()
                stage = .failed(Self.friendly(error))
            }
            refresh()
        }
    }

    func closeFlow() {
        if case .review = stage, let before = draftBeforeReset {
            draft = before
            recompute()
        }
        draftBeforeReset = nil
        flow = nil
    }


    // MARK: Uninstall

    /// Safety rule 9: every type FileRouter manages goes back first; only then is the app removed.
    func beginUninstall() {
        guard !isBusy, confirmDiscardingEdits("Uninstalling") else { return }
        let config = saved
        let engine = engine
        Task {
            let result = await Task.detached { Result { try engine.plan(Engine.releasingAll(config)) } }.value
            switch result {
            case .success(let plan):
                uninstallPlan = plan
                uninstallRows = plan.changes.map { rowForUninstall($0, plan) }
                uninstallDeletesData = false
                stage = .uninstallReview
                flow = .changes
            case .failure(let error):
                report(Self.friendly(error))
            }
        }
    }

    private func rowForUninstall(_ change: Change, _ plan: PlannedApply) -> ChangeRow {
        let exts = plan.extensions(for: change.key)
        let summary = ChangeSummary.make(
            change, extensions: exts, actual: actual, isRelease: true,
            helperBundleID: Identity.helperBundleID, helperEditor: saved.helperEditor)
        let label = change.key == Desired.noExtensionKey
            ? "Files without extension"
            : (exts.isEmpty ? TypeResolver.label(for: change.key) : exts.map { "." + $0 }.joined(separator: "  "))
        var uti: String?
        if case .contentType(let id) = change.key { uti = id }
        return ChangeRow(
            id: change.key.description, key: change.key, extensions: exts, label: label, uti: uti,
            ext: exts.first ?? "", from: summary.from, to: summary.to, viaHelper: false, kind: .release, warnings: [])
    }

    func confirmUninstall() {
        guard !isBusy, let plan = uninstallPlan else { return }
        let deleteData = uninstallDeletesData
        stage = .working
        progress = "Putting your file types back…"
        let engine = engine, config = saved
        let report: @Sendable (String) -> Void = { message in
            Task { @MainActor in AppModel.current?.progress = message }
        }
        Task {
            do {
                let result = try await Task.detached {
                    try engine.prepareUninstall(config, approved: plan, deleteData: deleteData, progress: report)
                }.value
                var message = "Every file type FileRouter managed is back to how it was before FileRouter"
                message += result.apply.skippedReleases.isEmpty
                    ? ". " : ", except \(result.apply.skippedReleases.count) that other apps changed since; those were left as they are. "
                if let kept = result.keptConfig {
                    message += "Your settings file is kept at \(kept.path), so reinstalling shows your choices again. "
                }
                do {
                    try await NSWorkspace.shared.recycle([Bundle.main.bundleURL])
                    message += "FileRouter has been moved to the Trash."
                } catch {
                    message += "Move FileRouter to the Trash yourself to finish (\(error.localizedDescription))."
                }
                stage = .uninstalled(message)
            } catch EngineError.changedSinceReview {
                stage = .failed("Your settings changed while the list was open. Nothing was removed. Choose Uninstall again to see the new list.")
            } catch {
                loadConfig()
                stage = .failed(Self.friendly(error) + " FileRouter was not removed.")
                refresh()
            }
        }
    }

    // MARK: History

    func showHistory() {
        guard !isBusy else { return }
        loadHistory()
        flow = .history
    }

    func loadHistory() {
        let engine = engine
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
            case .success(let records): history = records
            case .failure(let error): report(Self.friendly(error))
            }
            snapshots = result.1
        }
    }

    /// Reverses `record` and every newer change that isn't undone yet. The History rows already show
    /// what each change did, so this only asks for confirmation.
    func beginUndoBack(to record: JournalRecord) {
        guard !isBusy, confirmDiscardingEdits("Undo") else { return }
        let records: [JournalRecord]
        do {
            records = try engine.recordsToUndo(backTo: record.id)
        } catch {
            return report(Self.friendly(error))
        }
        guard !records.isEmpty else { return report("That change is already undone.") }
        let types = Set(records.flatMap { $0.changes.map(\.key) }).count
        let confirm = NSAlert()
        confirm.messageText = records.count == 1
            ? "Undo the change from \(record.date.formatted(date: .abbreviated, time: .shortened))?"
            : "Undo \(records.count) changes, back to \(record.date.formatted(date: .abbreviated, time: .shortened))?"
        confirm.informativeText = (types == 0 ? "Only your choices go back." : "\(types) file type\(types == 1 ? "" : "s") go back to how they were before.")
            + " Types other apps changed since are left alone. A snapshot is saved first."
        confirm.addButton(withTitle: records.count == 1 ? "Undo" : "Undo \(records.count) Changes")
        confirm.addButton(withTitle: "Cancel")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        confirmUndoBack(records)
    }

    func confirmUndoBack(_ records: [JournalRecord]) {
        guard !isBusy, let target = records.last else { return }
        let shown = records.map(\.id)
        stage = .working
        flow = .changes
        progress = "Starting…"
        let engine = engine
        let report: @Sendable (String) -> Void = { message in
            Task { @MainActor in AppModel.current?.progress = message }
        }
        Task {
            do {
                let result = try await Task.detached {
                    try engine.undoBack(to: target.id, shown: shown, progress: report)
                }.value
                stage = .undone(result)
                refresh { self.loadConfig() }
            } catch {
                loadConfig()
                stage = .failed(Self.friendly(error))
                refresh()
            }
        }
    }

    /// One line for a record in the history: what kind of change, and how big.
    func historyTitle(_ r: JournalRecord) -> String {
        let kind = r.note == "apply" ? "Apply" : r.note == "ask macOS" ? "Ask macOS" : r.note.capitalized
        let types = r.changes.count
        let choices = r.configBefore != r.configAfter && r.configAfter != nil
        var parts = [kind]
        if types > 0 { parts.append("\(types) file type\(types == 1 ? "" : "s")") }
        if choices && types == 0 { parts.append("choices only") } else if choices { parts.append("and choices") }
        return parts.joined(separator: " · ")
    }

    // MARK: Finder service

    /// Finder › Services › "Always Open This Kind With…" on `url`.
    func quickChoose(_ url: URL) {
        guard !isBusy else { return report("FileRouter is applying a change. Try again in a moment.") }
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            && (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) != true
        let ext = url.pathExtension.lowercased()
        var refusal: String?
        var groupID: String?
        if isFolder {
            refusal = "FileRouter sets apps for kinds of files, not folders."
        } else if (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)?.conforms(to: .unixExecutable) == true, ext.isEmpty {
            refusal = "This is a program. FileRouter leaves programs alone, so they keep running in Terminal."
        } else if ext.isEmpty {
            groupID = Catalog.noExtensionID
        } else if let why = TypeGuard.reason(forExtension: ext) {
            refusal = why
        } else {
            groupID = Catalog.groups.first { !$0.isNoExtension && draft.extensions(of: $0).contains(ext) }?.id
                ?? Linking.otherCategory(sharing: ext, adding: "", in: draft, keyFor: TypeResolver.key(for:))?.group.id
        }
        if let groupID, Catalog.group(groupID)?.isReadOnly == true {
            refusal = "Disk images and installers stay with the apps macOS chooses."
        }
        quickTarget = QuickTarget(url: url, ext: ext, groupID: groupID, refusal: refusal)
        stage = .review
        flow = .quickChoose
    }

    /// Sets the chosen app for the picked file's kind (adding it to `groupID` if it's new), then
    /// shows the usual review.
    func confirmQuickChoose(app: String, addTo groupID: String?) {
        guard let target = quickTarget else { return }
        if target.ext.isEmpty {
            draft.groups[Catalog.noExtensionID] = app
        } else {
            let group = target.groupID ?? groupID
            if let group, Catalog.group(group)?.extensions.contains(target.ext) == false,
                !(draft.custom[group] ?? []).contains(target.ext)
            {
                draft.custom[group, default: []].append(target.ext)
                buildGroups()
            }
            setFormat(target.ext, .app(app))
            if let group { selection = group }
        }
        quickTarget = nil
        beginApply()
    }
}
