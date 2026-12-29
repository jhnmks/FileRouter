import AppKit
import CoreServices
import Foundation
import UniformTypeIdentifiers

/// Everything `Engine` does to macOS outside the preferences file: restarting lsd, registering
/// the helper, and waiting. Tests pass stubs; the live hooks refuse to run for a test folder.
public struct SystemHooks: Sendable {
    public let isLive: Bool
    public let restartLSD: @Sendable () throws -> Void
    /// Returns whether LaunchServices accepted the registration.
    public let registerHelper: @Sendable (URL) -> Bool
    /// Where LaunchServices currently finds the helper.
    public let registeredHelper: @Sendable () -> URL?
    public let wait: @Sendable (Double) -> Void
    /// macOS's own way to set a default (asks the user to confirm). Bundle ID, type identifier.
    public let setDefault: @Sendable (String, String) async throws -> Void
    /// Makes LaunchServices forget an app (used by uninstall). Returns whether that worked.
    public let unregister: @Sendable (URL) -> Bool

    public init(
        isLive: Bool = false,
        restartLSD: @escaping @Sendable () throws -> Void,
        registerHelper: @escaping @Sendable (URL) -> Bool,
        registeredHelper: @escaping @Sendable () -> URL?,
        wait: @escaping @Sendable (Double) -> Void,
        setDefault: @escaping @Sendable (String, String) async throws -> Void = { _, _ in },
        unregister: @escaping @Sendable (URL) -> Bool = { _ in true }
    ) {
        self.unregister = unregister
        self.isLive = isLive
        self.restartLSD = restartLSD
        self.registerHelper = registerHelper
        self.registeredHelper = registeredHelper
        self.wait = wait
        self.setDefault = setDefault
    }

    public static let live = SystemHooks(
        isLive: true,
        restartLSD: { try LaunchServicesControl.restartLSD() },
        registerHelper: { LSRegisterURL($0 as CFURL, true) == noErr },
        registeredHelper: { LaunchServicesControl.appURL(bundleID: Identity.helperBundleID) },
        wait: { Thread.sleep(forTimeInterval: $0) },
        setDefault: { bundleID, uti in
            guard let app = LaunchServicesControl.appURL(bundleID: bundleID), let type = UTType(uti) else {
                throw CocoaError(.fileNoSuchFile)
            }
            try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: type)
        },
        unregister: { url in
            let p = Process()
            p.executableURL = URL(fileURLWithPath:
                "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister")
            p.arguments = ["-u", url.path]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            // Waiting on a process that never started can crash (review 2, L15).
            do { try p.run() } catch { return false }
            p.waitUntilExit()
            return p.terminationStatus == 0
        })
}
