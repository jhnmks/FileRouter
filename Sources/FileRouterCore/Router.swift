import Foundation

public enum RouteReason: String, Sendable, Equatable {
    /// Text (or unreadable) file sent to the configured editor.
    case editor
    /// Configured editor is not installed; sent to TextEdit.
    case editorMissing
    /// Binary file handled by `binaryAction`.
    case binary
    /// Target would be the helper itself (an endless loop); revealed instead.
    case loopGuard
    /// Nothing installed to open it with.
    case noApp
    /// The settings file couldn't be read; files are shown in Finder rather than guessed at.
    case brokenConfig
    /// A smart extension (.ts) that turned out to be video.
    case video
    /// A smart extension (.ts) that turned out to be text (TypeScript).
    case code
    /// Video whose chosen app isn't installed: sent to another video app (review 2, H8).
    case videoAppMissing
}

public enum RouteDecision: Sendable, Equatable, CustomStringConvertible {
    case open(bundleID: String, reason: RouteReason)
    case reveal(reason: RouteReason)

    public var description: String {
        switch self {
        case .open(let id, let reason): "open \(id) (\(reason.rawValue))"
        case .reveal(let reason): "reveal in Finder (\(reason.rawValue))"
        }
    }
}

/// Pure: where the helper sends one file. No system calls; installed-app lookups are injected.
public struct Router: Sendable {
    public let config: RouterConfig
    public let helperBundleID: String
    /// The app that handled files without an extension before FileRouter (for `binaryAction = original`).
    public let originalApp: String
    /// macOS's default app for plain text, used when no editor is chosen (owner decision D4).
    /// Looked up only when a decision needs it (review 2, B12).
    public var systemTextEditor: String { systemTextEditorLookup() }
    private let systemTextEditorLookup: @Sendable () -> String

    public init(
        config: RouterConfig, helperBundleID: String, originalApp: String = RouterConfig.fallbackEditor,
        systemTextEditor: String = RouterConfig.fallbackEditor
    ) {
        self.init(
            config: config, helperBundleID: helperBundleID, originalApp: originalApp,
            systemTextEditorLookup: { systemTextEditor })
    }

    public init(
        config: RouterConfig, helperBundleID: String, originalApp: String = RouterConfig.fallbackEditor,
        systemTextEditorLookup: @escaping @Sendable () -> String
    ) {
        self.config = config
        self.helperBundleID = helperBundleID
        self.originalApp = originalApp
        self.systemTextEditorLookup = systemTextEditorLookup
    }

    private var editor: String { config.helperEditor ?? systemTextEditor }

    public func decide(_ kind: ContentKind, isInstalled: (String) -> Bool) -> RouteDecision {
        switch kind {
        case .binary:
            switch config.binaryAction {
            case .reveal: return .reveal(reason: .binary)
            case .editor: return resolve(editor, reason: .binary, isInstalled: isInstalled)
            case .original: return resolve(originalApp, reason: .binary, isInstalled: isInstalled)
            }
        case .text, .unreadable:
            // Unreadable files go to the editor so it can show its own permission error.
            return resolve(editor, reason: .editor, isInstalled: isInstalled)
        }
    }

    /// A file with a smart extension (.ts), review 2 H8.
    ///
    /// - Video: the video category's app, else `originalVideoApp` (what opened .ts before
    ///   FileRouter), else `systemVideoApp` (macOS's default for movies), else Finder. Never a
    ///   text editor: fallbacks that are TextEdit or the text category's app are skipped.
    /// - Text: the text category's app, else macOS's plain-text app, else TextEdit.
    /// - Neither (binary, unreadable): `binaryAction` (owner decision D4).
    ///
    /// The fallback lookups are closures so the caller only pays for them when they're needed.
    public func decideSmart(
        _ route: Catalog.SmartRoute, kind: ContentKind, isVideo: Bool,
        originalVideoApp: () -> String?, systemVideoApp: () -> String?,
        isInstalled: (String) -> Bool
    ) -> RouteDecision {
        if isVideo {
            return decideVideo(route, originalVideoApp: originalVideoApp, systemVideoApp: systemVideoApp, isInstalled: isInstalled)
        }
        switch kind {
        case .text: return resolveText(route, reason: .code, isInstalled: isInstalled)
        case .binary, .unreadable:
            switch config.binaryAction {
            case .reveal: return .reveal(reason: .binary)
            case .editor: return resolveText(route, reason: .binary, isInstalled: isInstalled)
            case .original: return resolve(RouterConfig.fallbackEditor, reason: .binary, isInstalled: isInstalled)
            }
        }
    }

    private func decideVideo(
        _ route: Catalog.SmartRoute, originalVideoApp: () -> String?, systemVideoApp: () -> String?,
        isInstalled: (String) -> Bool
    ) -> RouteDecision {
        let chosen = config.groups[route.videoGroup]
        if let chosen {
            if isHelper(chosen) { return .reveal(reason: .loopGuard) }
            if isInstalled(chosen) { return .open(bundleID: chosen, reason: .video) }
        }
        let reason: RouteReason = chosen == nil ? .video : .videoAppMissing
        let textApp = config.groups[route.textGroup]
        func usable(_ id: String?) -> String? {
            guard let id, !isHelper(id), !same(id, RouterConfig.fallbackEditor), !(textApp.map { same(id, $0) } ?? false),
                isInstalled(id)
            else { return nil }
            return id
        }
        if let app = usable(originalVideoApp()) ?? usable(systemVideoApp()) {
            return .open(bundleID: app, reason: reason)
        }
        return .reveal(reason: .noApp)
    }

    /// The text category's app, else macOS's plain-text app, else TextEdit.
    private func resolveText(_ route: Catalog.SmartRoute, reason: RouteReason, isInstalled: (String) -> Bool) -> RouteDecision {
        if let chosen = config.groups[route.textGroup] {
            if isHelper(chosen) || isInstalled(chosen) { return resolve(chosen, reason: reason, isInstalled: isInstalled) }
            let system = systemTextEditor
            if !isHelper(system), isInstalled(system) { return .open(bundleID: system, reason: .editorMissing) }
            return resolve(RouterConfig.fallbackEditor, reason: .editorMissing, isInstalled: isInstalled)
        }
        return resolve(systemTextEditor, reason: reason, isInstalled: isInstalled)
    }

    private func resolve(_ target: String, reason: RouteReason, isInstalled: (String) -> Bool) -> RouteDecision {
        // Never hand a file to ourselves: the helper is the default for these files, so it would loop.
        if isHelper(target) { return .reveal(reason: .loopGuard) }
        if isInstalled(target) { return .open(bundleID: target, reason: reason) }
        let fallback = RouterConfig.fallbackEditor
        if !isHelper(fallback), isInstalled(fallback) { return .open(bundleID: fallback, reason: .editorMissing) }
        return .reveal(reason: .noApp)
    }

    private func isHelper(_ id: String) -> Bool { same(id, helperBundleID) }

    private func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }
}
