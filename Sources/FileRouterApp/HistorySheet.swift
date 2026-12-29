import FileRouterCore
import FileRouterPlatform
import SwiftUI

/// Every change FileRouter made, newest first, with "Undo Back to Here", plus the snapshots.
struct HistorySheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                symbol: "clock.arrow.circlepath", tint: .accentColor, title: "History",
                subtitle: "FileRouter's last \(JournalStore.keep) changes, newest first. Undone changes stay in the list, crossed out. Click a change to see what it did. Undo Back to Here reverses that change and every newer one, together.")
            Divider()
            List {
                Section("Changes") {
                    // Review 2, L8: loading, failed and empty look different.
                    switch model.historyState {
                    case .loading:
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Reading the history…").foregroundStyle(.secondary)
                        }
                    case .failed(let message):
                        Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    case .loaded:
                        if model.history.isEmpty { Text("No changes yet.").foregroundStyle(.secondary) }
                    }
                    ForEach(model.history) { record in
                        HistoryRow(record: record)
                    }
                }
                Section {
                    ForEach(model.snapshots) { snap in
                        HStack(spacing: 10) {
                            Image(systemName: snap.isInitial ? "star.circle" : "camera")
                                .foregroundStyle(.secondary)
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(snap.isInitial ? "Before FileRouter changed anything" : Self.reason(snap.note))
                                Text(Self.when(snap.date) + " · \(snap.entries) entr\(snap.entries == 1 ? "y" : "ies")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(snap.id).font(.caption.monospaced()).foregroundStyle(.tertiary)
                                .help("Name for the command line: filerouter restore \(snap.id)")
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 1)
                    }
                } header: {
                    Text("Snapshots")
                } footer: {
                    // Review 2, L11: "initial" works differently.
                    Text("A full copy of the settings, saved before each change; the last \(SnapshotStore.keep) are kept. Restoring one overwrites everything since, including other apps' changes, so it's only offered on the command line: filerouter restore <id>. \"filerouter restore initial\" is gentler: it only puts back the types FileRouter manages, leaves other apps' changes alone, and clears your choices.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 300, maxHeight: .infinity)
            .layoutPriority(1)
            HStack {
                Button("Show Snapshots in Finder") { model.revealSnapshots() }
                Spacer()
                Button("Done") { model.closeFlow() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .padding(16)
        }
        // Same size as the review sheets: room for expanded changes.
        .frame(minWidth: 860, idealWidth: 1000, maxWidth: 1300)
        .frame(minHeight: 620, idealHeight: 820, maxHeight: .infinity)
    }
}

extension HistorySheet {
    /// "Today at 14:43", "Yesterday at 23:10", "27 Dec 2026 at 11:34".
    static func when(_ date: Date?) -> String {
        guard let date else { return "Unknown time" }
        let cal = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(date) { return "Today at \(time)" }
        if cal.isDateInYesterday(date) { return "Yesterday at \(time)" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    /// Why the snapshot was taken, in plain words.
    static func reason(_ note: String) -> String {
        switch note {
        case "before apply": "Before an apply"
        case "before undo": "Before an undo"
        case "before Ask macOS": "Before asking macOS"
        case "before uninstall": "Before uninstalling"
        case "manual": "Saved by hand"
        case "selftest before": "Before the self-test"
        case "": "Snapshot"
        default:
            note.hasPrefix("before restore") ? "Before restoring a snapshot"
                : note.prefix(1).uppercased() + note.dropFirst()
        }
    }
}

/// One change; expand it to see each file type and choice it changed.
private struct HistoryRow: View {
    @Environment(AppModel.self) private var model
    let record: JournalRecord
    private let open = State(initialValue: false)

    var body: some View {
        DisclosureGroup(isExpanded: open.projectedValue) {
            RecordDetails(record: record)
                .padding(.leading, 30)
        } label: {
            summary
        }
    }

    private var summary: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint).frame(width: 20)
                .accessibilityLabel(status)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.historyTitle(record)).strikethrough(record.isUndone, color: .secondary)
                Text(HistorySheet.when(record.date) + " · " + status)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !record.isUndone {
                Button("Undo Back to Here…") { model.beginUndoBack(to: record) }
                    .disabled(!model.canAct)
            }
        }
        .padding(.vertical, 2)
    }

    private var status: String {
        if record.isUndone { return "undone" }
        if record.needsRecovery { return "didn't finish" }
        return "applied"
    }

    private var icon: String {
        if record.isUndone { return "arrow.uturn.backward.circle" }
        if record.needsRecovery { return "exclamationmark.triangle.fill" }
        return "checkmark.circle.fill"
    }

    private var tint: Color {
        if record.isUndone { return .secondary }
        if record.needsRecovery { return .orange }
        return .green
    }
}
