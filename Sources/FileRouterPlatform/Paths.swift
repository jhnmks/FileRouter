import FileRouterCore
import Foundation

public enum Identity {
    public static let appBundleID = "local.filerouter-app"
    public static let helperBundleID = "local.filerouter-app.helper"

    /// The one check for "is this FileRouter Helper?" (review 2, B11). Bundle IDs ignore case.
    public static func isHelper(_ bundleID: String?) -> Bool {
        bundleID?.caseInsensitiveCompare(helperBundleID) == .orderedSame
    }

    /// An entry that sends files to the helper, in any role. Such an entry is always FileRouter's.
    public static func usesHelper(_ entry: HandlerEntry) -> Bool {
        entry.roles.values.contains(where: isHelper)
    }

    /// The one answer to "which types use the helper?" (review 2, B2): for the moved-app repair,
    /// the recheck after a restart, the notices and uninstall.
    public static func keysUsingHelper(_ entries: [HandlerEntry]) -> [HandlerKey] {
        Array(Set(entries.filter(usesHelper).compactMap(\.key))).sorted()
    }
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
