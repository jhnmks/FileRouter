import AppKit
import Foundation
import UniformTypeIdentifiers

public enum LSDError: Error, CustomStringConvertible {
    case killallFailed(Int32)

    public var description: String {
        switch self {
        case .killallFailed(let code): "killall lsd exited with \(code)"
        }
    }
}

public enum LaunchServicesControl {
    /// lsd reads handler preferences only at startup; launchd restarts it right away.
    /// Call once per batch.
    public static func restartLSD(settle: Duration = .seconds(2)) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["lsd"]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw LSDError.killallFailed(process.terminationStatus)
        }
        Thread.sleep(forTimeInterval: settle.seconds)
    }

    /// The app a double-click would use for this file, as a lowercased bundle ID.
    public static func defaultAppBundleID(forFile url: URL) -> String? {
        NSWorkspace.shared.urlForApplication(toOpen: url)
            .flatMap { Bundle(url: $0)?.bundleIdentifier?.lowercased() }
    }

    public static func appURL(bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    public struct FileTypeInfo: Sendable {
        public let contentType: String?
        public let supertypes: [String]
        public let defaultApp: String?
    }

    public static func describe(file url: URL) -> FileTypeInfo {
        let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType
        let supers = type.map { Array($0.supertypes).map(\.identifier).sorted() } ?? []
        return FileTypeInfo(
            contentType: type?.identifier, supertypes: supers,
            defaultApp: defaultAppBundleID(forFile: url))
    }
}

extension Duration {
    var seconds: Double {
        let c = components
        return Double(c.seconds) + Double(c.attoseconds) / 1e18
    }
}
