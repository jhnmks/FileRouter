import Foundation

public enum Identity {
    public static let appBundleID = "local.filerouter-app"
    public static let helperBundleID = "local.filerouter-app.helper"
}

public struct Paths: Sendable {
    public let home: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    /// True only for the real home folder. Anything else (tests) must never reach the real
    /// LaunchServices settings, lsd or helper registration.
    public var isSystem: Bool {
        let real = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().standardizedFileURL
        return home.resolvingSymlinksInPath().standardizedFileURL.path == real.path
    }

    public static let lsDomain = "com.apple.LaunchServices/com.apple.launchservices.secure"

    public var lsPreferencesFile: URL {
        home.appending(path: "Library/Preferences/\(Self.lsDomain).plist")
    }

    /// Machine-specific state: snapshots, journal, lock. Not for dotfiles.
    public var stateDirectory: URL { home.appending(path: "Library/Application Support/FileRouter") }
    public var snapshotsDirectory: URL { stateDirectory.appending(path: "snapshots") }
    public var journalFile: URL { stateDirectory.appending(path: "journal.json") }
    public var lockFile: URL { stateDirectory.appending(path: "lock") }
    /// The config as it was last applied (the "before" side of the next undo record).
    public var appliedConfigFile: URL { stateDirectory.appending(path: "applied-config.json") }
    /// Per type: the entries from just before FileRouter took it, and what FileRouter last wrote.
    public var ownershipFile: URL { stateDirectory.appending(path: "ownership.json") }
    public var configBackupsDirectory: URL { stateDirectory.appending(path: "config-backups") }

    /// What the user wants. Safe to keep in dotfiles.
    public var configFile: URL { home.appending(path: ".config/filerouter/config.json") }
}
