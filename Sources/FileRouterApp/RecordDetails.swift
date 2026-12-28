import FileRouterCore
import FileRouterPlatform
import SwiftUI

/// What one history record changed: each file type with its app before and after, and any changed
/// choices. `reversed` shows the direction an undo goes (after -> before).
struct RecordDetails: View {
    @Environment(AppModel.self) private var model
    let record: JournalRecord
    var reversed = false

    var body: some View {
        let choices = choiceRows
        VStack(alignment: .leading, spacing: 6) {
            ForEach(record.changes, id: \.key) { change in
                TypeChangeRow(
                    label: label(for: change.key),
                    from: (reversed ? change.after : change.before).first?.roleAll,
                    to: (reversed ? change.before : change.after).first?.roleAll)
            }
            ForEach(choices) { c in
                HStack(spacing: 8) {
                    Image(systemName: c.symbol).foregroundStyle(.secondary).frame(width: 22)
                    Text(c.title).font(.callout.monospaced())
                    Spacer()
                    Text(c.detail).font(.callout).foregroundStyle(.secondary)
                }
            }
            if record.changes.isEmpty && choices.isEmpty {
                Text("No details were recorded for this change.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    /// Choices are stored as the whole settings file before and after.
    private var choiceRows: [AppModel.SettingChange] {
        guard let afterData = record.configAfter, let after = try? ConfigStore.decode(afterData) else { return [] }
        let before = record.configBefore.flatMap { try? ConfigStore.decode($0) } ?? RouterConfig()
        return reversed ? model.choiceChanges(from: after, to: before) : model.choiceChanges(from: before, to: after)
    }

    private func label(for key: HandlerKey) -> String {
        if key == Desired.noExtensionKey { return "Files without extension" }
        let slots = (record.ownershipAfter ?? []) + (record.ownershipBefore ?? [])
        if let exts = slots.first(where: { $0.key == key })?.value?.extensions, !exts.isEmpty {
            return exts.map { "." + $0 }.joined(separator: "  ")
        }
        return TypeResolver.label(for: key)
    }
}

private struct TypeChangeRow: View {
    let label: String
    let from: String?
    let to: String?

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(.callout.monospaced()).lineLimit(1)
            Spacer(minLength: 8)
            if from?.lowercased() == to?.lowercased() {
                Image(systemName: "lock.fill").foregroundStyle(.secondary).help("Saved so other apps can't take it over")
                AppBadge(bundleID: to, placeholder: "macOS Decides").font(.callout)
            } else {
                AppBadge(bundleID: from, placeholder: "macOS Decides").font(.callout).foregroundStyle(.secondary)
                Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                AppBadge(bundleID: to, placeholder: "macOS Decides").font(.callout)
            }
        }
    }
}
