import Foundation

/// Finder › Services › "Always Open This Kind With…": the choice added to a config. Pure.
public enum FinderChoice {
    /// What the choice is for. For .ts the user says which files (owner decision D3).
    public enum Scope: Hashable, Sendable {
        /// Just this kind of file (every extension but .ts).
        case kind
        /// .ts TypeScript: the Source Code category's app.
        case typescript
        /// .ts video: the Video category's app.
        case video
        /// Every .ts file, video included, in one app.
        case everyFile
    }

    /// Adds the choice of `app` for files with `ext` ("" = no extension) to `config`.
    /// - `groupID`: the category the extension is in; `addTo`: where to add it if it's in none.
    public static func apply(
        _ config: inout RouterConfig, ext: String, groupID: String?, addTo: String?, app: String, scope: Scope,
        keyFor: (String) -> HandlerKey?
    ) {
        if ext.isEmpty {
            config.groups[Catalog.noExtensionID] = app
            return
        }
        let linked = [ext] + Linking.siblings(of: ext, in: config, keyFor: keyFor)
        switch scope {
        case .typescript, .video:
            guard let route = Catalog.smartRoutes[ext] else { return }
            config.groups[scope == .video ? route.videoGroup : route.textGroup] = app
            // .ts follows its category again, so FileRouter Helper checks each file.
            for e in linked {
                config.overrides[e] = nil
                config.excluded.remove(e)
            }
        case .kind, .everyFile:
            if let group = groupID ?? addTo, Catalog.group(group)?.extensions.contains(ext) == false,
                !(config.custom[group] ?? []).contains(ext)
            {
                config.custom[group, default: []].append(ext)
            }
            for e in linked {
                config.overrides[e] = app
                config.excluded.remove(e)
            }
        }
    }
}
