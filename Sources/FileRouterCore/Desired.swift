import Foundation

/// What the config asks for, in LaunchServices terms.
public struct DesiredState: Sendable, Equatable {
    /// Key -> bundle ID that should open it.
    public var handlers: [HandlerKey: String] = [:]
    /// Key -> the extensions that produced it ("" = files without an extension). For labels and checks.
    public var extensions: [HandlerKey: [String]] = [:]

    public init() {}
}

public enum Desired {
    public static let noExtensionKey = HandlerKey.type("public.data")

    /// Groups first (in catalog order), then per-extension overrides, which win.
    /// `keyFor` turns an extension into its key; nil skips it (unknown or forbidden).
    public static func build(
        _ config: RouterConfig, helperBundleID: String, keyFor: (String) -> HandlerKey?
    ) -> DesiredState {
        var state = DesiredState()
        func add(_ ext: String, _ key: HandlerKey, _ app: String, override: Bool) {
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
                if let key = keyFor(ext) { add(ext, key, app, override: false) }
            }
        }
        for ext in config.overrides.keys.sorted() where !config.excluded.contains(ext) {
            if let key = keyFor(ext) { add(ext, key, config.overrides[ext]!, override: true) }
        }
        return state
    }

    /// Changes needed to reach `desired`.
    /// - Keys FileRouter managed before but no longer wants go back to their entries in `initial`.
    /// - A key with no entry that already opens with the wanted app is left alone.
    public static func changes(
        current: [HandlerEntry], desired: DesiredState, managedBefore: Set<HandlerKey>,
        initial: [HandlerEntry], isAlreadyEffective: (HandlerKey, String) -> Bool
    ) -> [Change] {
        var targets: [HandlerKey: [HandlerEntry]] = [:]
        for (key, app) in desired.handlers {
            if Planner.matches(key, in: current).isEmpty, isAlreadyEffective(key, app) { continue }
            targets[key] = [HandlerEntry.make(key, roleAll: app)]
        }
        for key in managedBefore where desired.handlers[key] == nil {
            targets[key] = Planner.matches(key, in: initial)
        }
        return Planner.plan(current: current, targets: targets)
    }
}
