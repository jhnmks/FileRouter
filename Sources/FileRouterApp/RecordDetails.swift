import FileRouterCore
import FileRouterPlatform
import SwiftUI

/// What one history record changed: each file type with its app before and after, and any changed
/// choices.
struct RecordDetails: View {
    @Environment(AppModel.self) private var model
    let record: JournalRecord
    /// Decoded once per record, not on every redraw (review 2, B12).
    private let configs: (before: RouterConfig, after: RouterConfig)?

    init(record: JournalRecord) {
        self.record = record
        if let data = record.configAfter, let after = try? ConfigStore.decode(data) {
            configs = (record.configBefore.flatMap { try? ConfigStore.decode($0) } ?? RouterConfig(), after)
        } else {
            configs = nil
        }
    }

    var body: some View {
        let choices = choiceRows
        VStack(alignment: .leading, spacing: 6) {
            ForEach(record.changes, id: \.key) { change in
                TypeChangeRow(
                    icon: icon(for: change.key), label: label(for: change.key), from: change.before.first?.roleAll,
                    to: change.after.first?.roleAll)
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
        guard let configs else { return [] }
        return model.choiceChanges(from: configs.before, to: configs.after)
    }

    private func extensions(for key: HandlerKey) -> [String] {
        let slots = (record.ownershipAfter ?? []) + (record.ownershipBefore ?? [])
        return slots.first { $0.key == key }?.value?.extensions ?? []
    }

    private func label(for key: HandlerKey) -> String {
        TypeResolver.label(for: key, extensions: extensions(for: key))
    }

    /// The icon Finder shows for this kind of file, as in the review sheet.
    private func icon(for key: HandlerKey) -> NSImage {
        var uti: String?
        if case .contentType(let id) = key { uti = id }
        let ext = extensions(for: key).first ?? TypeResolver.probeExtension(for: key) ?? ""
        return model.icons.file(uti: uti, ext: ext)
    }
}

private struct TypeChangeRow: View {
    let icon: NSImage
    let label: String
    let from: String?
    let to: String?

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: icon).resizable().frame(width: 22, height: 22)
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
