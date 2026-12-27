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

    public static let lsDomain = "com.apple.LaunchServices/com.apple.launchservices.secure"

    public var lsPreferencesFile: URL {
        home.appending(path: "Library/Preferences/\(Self.lsDomain).plist")
    }

    /// Machine-specific state: snapshots, journal, lock. Not for dotfiles.
    public var stateDirectory: URL { home.appending(path: "Library/Application Support/FileRouter") }
    public var snapshotsDirectory: URL { stateDirectory.appending(path: "snapshots") }
    public var journalFile: URL { stateDirectory.appending(path: "journal.json") }
    public var lockFile: URL { stateDirectory.appending(path: "lock") }

    /// What the user wants. Safe to keep in dotfiles.
    public var configFile: URL { home.appending(path: ".config/filerouter/config.json") }
}
