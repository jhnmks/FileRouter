import Foundation

/// What the config asks for, in LaunchServices terms.
public struct DesiredState: Sendable, Equatable {
    /// Key -> bundle ID that should open it.
    public var handlers: [HandlerKey: String] = [:]
    /// Key -> the extensions that produced it ("" = files without an extension). For labels and checks.
    public var extensions: [HandlerKey: [String]] = [:]

    public init() {}
}

/// The changes to reach a desired state, and the types left alone.
public struct DesiredChanges: Sendable, Equatable {
    public let changes: [Change]
    /// Types FileRouter wanted to release, but another app changed them since. They're left as they
    /// are and FileRouter stops managing them.
    public let skippedReleases: [HandlerKey]
}

public enum Desired {
    public static let noExtensionKey = HandlerKey.type("public.data")

    /// The one answer to "where does FileRouter Helper send text files of these extensions?"
    /// (review 2, B3): the Source Code app for .ts, the chosen editor for files without an
    /// extension. nil: macOS's app for plain text.
    public static func helperTarget(for exts: [String], in config: RouterConfig) -> String? {
        if let route = exts.lazy.compactMap({ Catalog.smartRoutes[$0] }).first { return config.groups[route.textGroup] }
        return config.helperEditor
    }

    /// The one "is this the helper?" check in Core, where the bundle ID is passed in (review 2, B11).
    public static func isHelper(_ id: String?, _ helperBundleID: String) -> Bool {
        id?.caseInsensitiveCompare(helperBundleID) == .orderedSame
    }

    /// Groups first (in catalog order), then per-extension overrides, which win.
    /// `keyFor` turns an extension into its key; nil skips it (unknown or forbidden).
    public static func build(
        _ raw: RouterConfig, helperBundleID: String, keyFor: (String) -> HandlerKey?
    ) -> DesiredState {
        let config = raw.normalized().config
        var state = DesiredState()
        func add(_ ext: String, _ key: HandlerKey, _ app: String, override: Bool) {
            // Only the "files without an extension" category may produce public.data.
            guard key != noExtensionKey || ext.isEmpty else { return }
            // Only those files and smart extensions (.ts) may go to the helper.
            if isHelper(app, helperBundleID) {
                guard ext.isEmpty || Catalog.smartRoutes[ext] != nil else { return }
            }
            if override || state.handlers[key] == nil { state.handlers[key] = app }
            if !(state.extensions[key] ?? []).contains(ext) { state.extensions[key, default: []].append(ext) }
        }
        for group in Catalog.groups where !group.isReadOnly {
            guard let app = config.groups[group.id] else { continue }
            if group.isNoExtension {
                // macOS won't let a normal app own public.data; the helper takes it and forwards text.
                add("", noExtensionKey, helperBundleID, override: true)
                continue
            }
            for ext in config.extensions(of: group)
            where config.overrides[ext] == nil && !config.excluded.contains(ext) {
                guard let key = keyFor(ext) else { continue }
                // .ts: video and TypeScript share it; the helper sends each file to the right app.
                add(ext, key, Catalog.smartRoutes[ext] != nil ? helperBundleID : app, override: false)
            }
        }
        for ext in config.overrides.keys.sorted() where !config.excluded.contains(ext) {
            if let key = keyFor(ext) { add(ext, key, config.overrides[ext]!, override: true) }
        }
        return state
    }

    /// Changes needed to reach `desired`.
    /// - Wanted keys get one entry for the chosen app (always, so other apps can't take them over).
    /// - Keys FileRouter manages but no longer wants go back to how they were just before FileRouter
    ///   took them, but only if FileRouter's entry is still there. Otherwise they're left alone.
    /// - `frozen` keys are left exactly as they are (for example: the chosen app isn't installed).
    public static func changes(
        current: [HandlerEntry], desired: DesiredState, ownership: [HandlerKey: Ownership],
        frozen: Set<HandlerKey> = []
    ) -> DesiredChanges {
        var targets: [HandlerKey: [HandlerEntry]] = [:]
        var skipped: [HandlerKey] = []
        for (key, app) in desired.handlers where !frozen.contains(key) {
            targets[key] = [HandlerEntry.make(key, roleAll: app)]
        }
        for (key, own) in ownership where desired.handlers[key] == nil && !frozen.contains(key) {
            if Planner.equivalent(Planner.matches(key, in: current), own.written) {
                targets[key] = own.original
            } else {
                skipped.append(key)
            }
        }
        return DesiredChanges(changes: Planner.plan(current: current, targets: targets), skippedReleases: skipped.sorted())
    }

    /// Ownership after applying: new keys remember their entries from just before FileRouter took
    /// them; released and skipped keys are dropped; frozen keys keep what they had.
    public static func ownershipAfter(
        _ before: [HandlerKey: Ownership], current: [HandlerEntry], desired: DesiredState,
        frozen: Set<HandlerKey> = []
    ) -> [HandlerKey: Ownership] {
        var out: [HandlerKey: Ownership] = [:]
        for (key, app) in desired.handlers {
            if frozen.contains(key) {
                if let own = before[key] { out[key] = own }
                continue
            }
            let written = [HandlerEntry.make(key, roleAll: app)]
            let exts = desired.extensions[key] ?? []
            if var own = before[key] {
                own.written = written
                own.extensions = exts
                out[key] = own
            } else {
                out[key] = Ownership(original: Planner.matches(key, in: current), written: written, extensions: exts)
            }
        }
        for key in frozen where out[key] == nil { if let own = before[key] { out[key] = own } }
        return out
    }
}
