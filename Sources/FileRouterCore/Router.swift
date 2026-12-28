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
    public let systemTextEditor: String

    public init(
        config: RouterConfig, helperBundleID: String, originalApp: String = RouterConfig.fallbackEditor,
        systemTextEditor: String = RouterConfig.fallbackEditor
    ) {
        self.config = config
        self.helperBundleID = helperBundleID
        self.originalApp = originalApp
        self.systemTextEditor = systemTextEditor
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

    /// A file with a smart extension (.ts): video goes to the video category's app, everything else
    /// to the text category's app. A category with no app falls back to macOS's choice for that kind.
    public func decideSmart(
        _ route: Catalog.SmartRoute, isVideo: Bool, systemVideoApp: String, systemTextApp: String,
        isInstalled: (String) -> Bool
    ) -> RouteDecision {
        let app = isVideo
            ? config.groups[route.videoGroup] ?? systemVideoApp
            : config.groups[route.textGroup] ?? systemTextApp
        return resolve(app, reason: isVideo ? .video : .code, isInstalled: isInstalled)
    }

    private func resolve(_ target: String, reason: RouteReason, isInstalled: (String) -> Bool) -> RouteDecision {
        // Never hand a file to ourselves: the helper is the default for these files, so it would loop.
        if isHelper(target) { return .reveal(reason: .loopGuard) }
        if isInstalled(target) { return .open(bundleID: target, reason: reason) }
        let fallback = RouterConfig.fallbackEditor
        if !isHelper(fallback), isInstalled(fallback) { return .open(bundleID: fallback, reason: .editorMissing) }
        return .reveal(reason: .noApp)
    }

    private func isHelper(_ id: String) -> Bool {
        id.caseInsensitiveCompare(helperBundleID) == .orderedSame
    }
}
