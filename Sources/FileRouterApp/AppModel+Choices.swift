import FileRouterCore
import FileRouterPlatform

/// "Your choices" in plain words, for the review and undo sheets.
extension AppModel {
    struct SettingChange: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let detail: String
    }

    /// What changed in FileRouter's own settings since the last apply, in plain words.
    /// Some of these change no file type (for example Not Set on an extension nothing opens).
    var settingChanges: [SettingChange] { choiceChanges(from: saved, to: draft) }

    func choiceChanges(from saved: RouterConfig, to draft: RouterConfig) -> [SettingChange] {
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
}
