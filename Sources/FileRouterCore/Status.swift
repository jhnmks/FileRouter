import Foundation

/// How one extension stands, worked out per macOS type from the same desired state the plan uses,
/// so the window, the review and the plan always agree.
public enum ExtensionStatus: Sendable, Equatable {
    /// FileRouter doesn't manage it; macOS decides.
    case unmanaged(now: String?)
    /// Opens with the chosen app.
    case matches(chosen: String)
    /// Chosen or changed in the window; takes effect when you apply.
    case pending(now: String?, chosen: String)
    /// Applied, but something else opens it now (taken over, or not in effect yet).
    case drift(now: String?, chosen: String)
    /// Set to Not Set; goes back to how it was before FileRouter when you apply.
    case releasing(now: String?)
    /// The chosen app isn't installed; FileRouter leaves the type as it is.
    case appMissing(chosen: String)
}

/// Everything needed to work out statuses. Pure: lookups are injected.
public struct StatusContext: Sendable {
    public let draft: RouterConfig
    public let saved: RouterConfig
    public let draftDesired: DesiredState
    public let savedDesired: DesiredState
    /// Extension -> bundle ID (lowercased) a double-click uses now. "" = no extension.
    public let actual: [String: String]
    public let helperBundleID: String
    public let missingApps: Set<String>
    /// Types the plan leaves alone because their app (or the app FileRouter Helper would send them
    /// to) isn't installed (review 2, M7).
    public let frozen: Set<HandlerKey>
    /// What FileRouter really applied: its ownership list. nil: assume the settings file was applied.
    /// After an upgrade put every type back, the choices then show as "not applied yet" instead of
    /// "taken over by another app" (review 2, M12).
    public let applied: [HandlerKey: Ownership]?
    private let keyFor: @Sendable (String) -> HandlerKey?

    public init(
        draft: RouterConfig, saved: RouterConfig, actual: [String: String], helperBundleID: String,
        missingApps: Set<String> = [], frozen: Set<HandlerKey> = [], applied: [HandlerKey: Ownership]? = nil,
        keyFor: @escaping @Sendable (String) -> HandlerKey?
    ) {
        self.draft = draft
        self.saved = saved
        self.actual = actual
        self.helperBundleID = helperBundleID
        self.missingApps = Set(missingApps.map { $0.lowercased() })
        self.frozen = frozen
        self.applied = applied
        self.keyFor = keyFor
        draftDesired = Desired.build(draft, helperBundleID: helperBundleID, keyFor: keyFor)
        savedDesired = Desired.build(saved, helperBundleID: helperBundleID, keyFor: keyFor)
    }

    public func key(for ext: String) -> HandlerKey? { keyFor(ext) }

    public func status(of ext: String) -> ExtensionStatus {
        let now = actual[ext]
        guard let key = keyFor(ext) else { return .unmanaged(now: now) }
        let noExt = key == Desired.noExtensionKey
        let managed = applied.map { $0[key] != nil } ?? (savedDesired.handlers[key] != nil)
        guard let wanted = draftDesired.handlers[key] else {
            return managed ? .releasing(now: now) : .unmanaged(now: now)
        }
        let applied: String? = self.applied.map { $0[key]?.written.first?.roleAll } ?? savedDesired.handlers[key]
        let route = Catalog.smartRoutes[ext]
        let viaHelper = Desired.isHelper(wanted, helperBundleID)
        // For files without an extension (and .ts) the type points at the helper; what changes is
        // the app it forwards to (audit H7).
        let chosen = viaHelper ? Desired.helperTarget(for: [ext], in: draft) ?? "" : wanted
        if frozen.contains(key) { return .appMissing(chosen: chosen.isEmpty ? wanted : chosen) }
        if !viaHelper, missingApps.contains(wanted.lowercased()) { return .appMissing(chosen: wanted) }
        var editorChanged = noExt && draft.helperEditor?.lowercased() != saved.helperEditor?.lowercased()
        if viaHelper, let route {
            editorChanged = draft.groups[route.textGroup]?.lowercased() != saved.groups[route.textGroup]?.lowercased()
                || draft.groups[route.videoGroup]?.lowercased() != saved.groups[route.videoGroup]?.lowercased()
        }
        if applied?.lowercased() != wanted.lowercased() || editorChanged {
            return .pending(now: now, chosen: chosen)
        }
        if now == wanted.lowercased() { return .matches(chosen: chosen) }
        // A new extension in a type that wasn't applied with it yet (audit M7).
        let appliedExts = self.applied?[key]?.extensions.nilIfEmpty ?? savedDesired.extensions[key] ?? []
        if !appliedExts.contains(ext) { return .pending(now: now, chosen: chosen) }
        return .drift(now: now, chosen: chosen)
    }
}

/// Extensions macOS treats as one type always open in the same app (owner decision D2).
public enum Linking {
    /// Other extensions in `config` that share `ext`'s type.
    public static func siblings(
        of ext: String, in config: RouterConfig, keyFor: (String) -> HandlerKey?
    ) -> [String] {
        guard let key = keyFor(ext) else { return [] }
        var out: [String] = []
        for group in Catalog.groups where !group.isNoExtension {
            for other in config.extensions(of: group) where other != ext && !out.contains(other) {
                if keyFor(other) == key { out.append(other) }
            }
        }
        return out
    }

    /// The category another extension of the same type is in, if it's a different category.
    public static func otherCategory(
        sharing ext: String, adding to: String, in config: RouterConfig, keyFor: (String) -> HandlerKey?
    ) -> (ext: String, group: TypeGroup)? {
        guard let key = keyFor(ext) else { return nil }
        for group in Catalog.groups where group.id != to && !group.isNoExtension {
            if let other = config.extensions(of: group).first(where: { keyFor($0) == key }) { return (other, group) }
        }
        return nil
    }

    /// Linked extensions with different choices (only possible in a hand-edited file).
    public static func conflicts(in config: RouterConfig, keyFor: (String) -> HandlerKey?) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        let all = Catalog.groups.filter { !$0.isNoExtension }.flatMap { config.extensions(of: $0) }
        for ext in all where !seen.contains(ext) {
            let group = [ext] + siblings(of: ext, in: config, keyFor: keyFor)
            group.forEach { seen.insert($0) }
            guard group.count > 1 else { continue }
            let choices = Set(group.map { e -> String in
                if config.excluded.contains(e) { return "not set" }
                return config.overrides[e]?.lowercased() ?? "category"
            })
            if choices.count > 1 {
                let names = group.map { "." + $0 }.joined(separator: " ")
                out.append(names + " share one macOS type but have different choices in your settings file. Pick one choice for all of them.")
            }
        }
        return out
    }
}

/// One planned change, described the same way in the window and on the command line (audit M11).
public struct ChangeSummary: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Will open in a different app.
        case switchApp
        /// Already opens in the chosen app; the entry is saved so other apps can't take it over.
        case lockIn
        /// No longer managed; goes back to how it was before FileRouter.
        case release
    }

    public let key: HandlerKey
    public let extensions: [String]
    /// What opens it now (lowercased), for an extension that actually changes.
    public let from: String?
    /// What will open it (nil: macOS decides).
    public let to: String?
    public let kind: Kind

    public static func make(
        _ change: Change, extensions: [String], actual: [String: String], isRelease: Bool,
        helperBundleID: String, helperEditor: String?
    ) -> ChangeSummary {
        let written = change.after.first?.roleAll?.lowercased()
        // For files without an extension and .ts, the helper forwards: show where files end up.
        let viaHelper = written.map { Desired.isHelper($0, helperBundleID) } ?? false
        let changing = extensions.first { actual[$0] != written } ?? extensions.first
        let from = changing.flatMap { actual[$0] }
        let kind: Kind
        if isRelease {
            kind = .release
        } else if let written, !extensions.isEmpty, extensions.allSatisfy({ actual[$0] == written }) {
            kind = .lockIn
        } else {
            kind = .switchApp
        }
        // Through the helper, show where files end up; nil there is macOS's plain-text app, never
        // "FileRouter Helper" (review 2, L7).
        return ChangeSummary(
            key: change.key, extensions: extensions, from: from, to: viaHelper ? helperEditor : written, kind: kind)
    }
}

extension Array {
    var nilIfEmpty: Self? { isEmpty ? nil : self }
}
