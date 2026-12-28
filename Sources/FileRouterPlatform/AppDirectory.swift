import FileRouterCore
import AppKit
import Foundation
import UniformTypeIdentifiers

public struct AppRef: Sendable, Hashable, Identifiable {
    public let bundleID: String
    public let name: String
    public let url: URL
    public var id: String { bundleID.lowercased() }
}

public enum AppDirectory {
    private static let hidden: Set<String> = [Identity.helperBundleID, Identity.appBundleID]

    public static func app(at url: URL) -> AppRef? {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        var name = FileManager.default.displayName(atPath: url.path)
        if name.hasSuffix(".app") { name.removeLast(4) }
        return AppRef(bundleID: id, name: name, url: url)
    }

    public static func app(bundleID: String) -> AppRef? {
        LaunchServicesControl.appURL(bundleID: bundleID).flatMap(app(at:))
    }

    /// Apps that can open these extensions, most widely supporting first. "" means plain text
    /// (what the helper forwards). TextEdit is always included.
    public static let maxCandidates = 30

    public static func candidates(forExtensions exts: [String]) -> [AppRef] {
        let types = exts.compactMap { $0.isEmpty ? UTType.plainText : UTType(filenameExtension: $0) }
        var found: [String: (app: AppRef, count: Int)] = [:]
        for type in types {
            var seenHere = Set<String>()
            for url in NSWorkspace.shared.urlsForApplications(toOpen: type) {
                guard let app = app(at: url), !hidden.contains(app.id), seenHere.insert(app.id).inserted else {
                    continue
                }
                found[app.id] = (found[app.id]?.app ?? app, (found[app.id]?.count ?? 0) + 1)
            }
        }
        var list = found.values.sorted {
            $0.count != $1.count ? $0.count > $1.count : $0.app.name.localizedCaseInsensitiveCompare($1.app.name) == .orderedAscending
        }.map(\.app)
        list = Array(list.prefix(maxCandidates))
        let textEdit = RouterConfig.fallbackEditor
        if !list.contains(where: { $0.id == textEdit.lowercased() }), let te = app(bundleID: textEdit) {
            list.append(te)
        }
        return list
    }
}
