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

}
