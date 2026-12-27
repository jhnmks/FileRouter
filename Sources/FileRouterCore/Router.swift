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

    public init(config: RouterConfig, helperBundleID: String, originalApp: String = RouterConfig.fallbackEditor) {
        self.config = config
        self.helperBundleID = helperBundleID
        self.originalApp = originalApp
    }

    public func decide(_ kind: ContentKind, isInstalled: (String) -> Bool) -> RouteDecision {
        switch kind {
        case .binary:
            switch config.binaryAction {
            case .reveal: return .reveal(reason: .binary)
            case .editor: return resolve(config.helperEditor, reason: .binary, isInstalled: isInstalled)
            case .original: return resolve(originalApp, reason: .binary, isInstalled: isInstalled)
            }
        case .text, .unreadable:
            // Unreadable files go to the editor so it can show its own permission error.
            return resolve(config.helperEditor, reason: .editor, isInstalled: isInstalled)
        }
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
