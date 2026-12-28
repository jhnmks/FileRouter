import FileRouterCore
import Foundation
import Testing

@testable import FileRouterPlatform

@Suite struct TypeGuardTests {
    @Test(arguments: [
        "shtm", "xht", "xhtm", "inetloc", "fileloc", "scptd", "saver", "jar", "mobileconfig", "sparsebundle",
        "cdr", "dylib", "html", "HTML", ".PKG", "command", "COMMAND", "tool", "app", "webloc", "dmg", "exe",
    ])
    func forbiddenExtensionsAreRefused(_ ext: String) {
        #expect(TypeGuard.reason(forExtension: ext) != nil, "\(ext) should be refused")
        #expect(TypeResolver.key(for: ext) == nil, "\(ext) should have no key")
    }

    @Test(arguments: ["py", "sh", "zsh", "js", "md", "json", "tf", "pdf", "jpg", "toml"])
    func catalogExtensionsAreAllowed(_ ext: String) {
        #expect(TypeGuard.reason(forExtension: ext) == nil, "\(ext) should be allowed")
    }

    /// Owner decision D5: any script type may be added; programs that run directly stay blocked.
    @Test func anyScriptTypeIsAllowedButRunnablesStayBlocked() {
        #expect(TypeGuard.reason(forExtension: "pm") == nil)
        #expect(TypeGuard.reason(forExtension: "rake") == nil)
        for ext in ["command", "tool", "scpt", "jar", "dylib", "exe", "app"] {
            #expect(TypeGuard.reason(forExtension: ext) != nil, "\(ext) must stay blocked")
        }
    }

    /// No built-in extension in a category you can set is ever refused.
    @Test func everyCatalogExtensionIsAllowed() {
        for group in Catalog.groups where !group.isReadOnly {
            for ext in group.extensions {
                #expect(TypeGuard.reason(forExtension: ext) == nil, ".\(ext) in \(group.title) must be allowed")
            }
        }
    }

    @Test func finalGuardRefusesForbiddenKeys() {
        #expect(TypeGuard.reason(forKey: .type("public.html"), writing: "dev.zed.zed") != nil)
        #expect(TypeGuard.reason(forKey: .type("public.xhtml"), writing: "dev.zed.zed") != nil)
        #expect(TypeGuard.reason(forKey: .type("com.apple.installer-package-archive"), writing: "x") != nil)
        #expect(TypeGuard.reason(forKey: Desired.noExtensionKey, writing: "dev.zed.zed") != nil)
        #expect(TypeGuard.reason(forKey: Desired.noExtensionKey, writing: Identity.helperBundleID) == nil)
        #expect(TypeGuard.reason(forKey: .type("public.json"), writing: "dev.zed.zed") == nil)
        // The helper may take .ts, but nothing else besides files without an extension.
        #expect(TypeGuard.reason(forKey: .type("public.mpeg-2-transport-stream"), writing: Identity.helperBundleID) == nil)
        #expect(TypeGuard.reason(forKey: .type("public.json"), writing: Identity.helperBundleID) != nil)
    }

    @Test func handEditedConfigCantReachForbiddenTypes() {
        let config = RouterConfig(
            groups: ["code": "dev.zed.Zed", "INSTALLERS": "x"],
            overrides: ["HTML": "dev.zed.Zed", "PKG": "x", "COMMAND": "x", "": "dev.zed.Zed", "shtm": "x"],
            custom: ["code": ["xht", "SHTM", "jpe"]])
        let d = Desired.build(config, helperBundleID: Identity.helperBundleID, keyFor: TypeResolver.key(for:))
        for key in d.handlers.keys {
            #expect(TypeGuard.reason(forKey: key, writing: d.handlers[key]!) == nil, "\(key) must not be planned")
        }
        #expect(d.handlers[Desired.noExtensionKey] == nil)
        #expect(d.handlers[.type("public.html")] == nil)
    }
}

@Suite struct CatalogTypeTests {
    /// The built-in catalog never puts one macOS type in two categories (audit H6).
    @Test func noTypeIsInTwoCategories() {
        var owner: [HandlerKey: String] = [:]
        for group in Catalog.groups where !group.isNoExtension && !group.isReadOnly {
            for ext in group.extensions {
                guard let key = TypeResolver.key(for: ext) else { continue }
                if let other = owner[key], other != group.id {
                    Issue.record(".\(ext) in \(group.id) shares \(key) with \(other)")
                }
                owner[key] = group.id
            }
        }
    }
}

@Suite struct ConfigStoreTests {
    @Test func missingFileMeansDefaults() throws {
        let box = try Sandbox()
        #expect(try ConfigStore(paths: box.paths).load() == RouterConfig())
        #expect(try ConfigStore(paths: box.paths).readRaw() == nil)
    }

    @Test func invalidJSONThrowsAndIsNotOverwritten() throws {
        let box = try Sandbox()
        try box.writeConfig("{ not json")
        let store = ConfigStore(paths: box.paths)
        #expect(throws: ConfigError.self) { try store.load() }
        #expect(throws: ConfigError.self) { try store.save(RouterConfig(groups: ["code": "x"])) }
        #expect(try store.readRaw() == Data("{ not json".utf8))
    }

    @Test func unknownValueThrows() throws {
        let box = try Sandbox()
        try box.writeConfig(#"{"binaryAction": "revael"}"#)
        #expect(throws: ConfigError.self) { try ConfigStore(paths: box.paths).load() }
    }

    @Test func unreadableFileThrows() throws {
        let box = try Sandbox()
        try box.writeConfig("{}")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: box.paths.configFile.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: box.paths.configFile.path) }
        #expect(throws: ConfigError.self) { try ConfigStore(paths: box.paths).readRaw() }
    }

    @Test func brokenLinkThrows() throws {
        let box = try Sandbox()
        let dir = box.paths.configFile.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: box.paths.configFile, withDestinationURL: box.home.appending(path: "nowhere.json"))
        #expect(throws: ConfigError.self) { try ConfigStore(paths: box.paths).readRaw() }
    }

    @Test func folderAtConfigPathThrows() throws {
        let box = try Sandbox()
        try FileManager.default.createDirectory(at: box.paths.configFile, withIntermediateDirectories: true)
        #expect(throws: ConfigError.self) { try ConfigStore(paths: box.paths).readRaw() }
    }

    @Test func savingKeepsALinkedFileLinked() throws {
        let box = try Sandbox()
        let dotfiles = box.home.appending(path: "dotfiles/config.json")
        try FileManager.default.createDirectory(at: dotfiles.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: dotfiles)
        try FileManager.default.createDirectory(
            at: box.paths.configFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: box.paths.configFile, withDestinationURL: dotfiles)

        try ConfigStore(paths: box.paths).save(RouterConfig(groups: ["code": "dev.zed.Zed"]))
        let isLink = try box.paths.configFile.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink
        #expect(isLink == true)
        #expect(try ConfigStore.decode(Data(contentsOf: dotfiles)).groups["code"] == "dev.zed.Zed")
    }

    @Test func restoreCreatesTheFolder() throws {
        let box = try Sandbox()
        try ConfigStore(paths: box.paths).restore(Data("{}".utf8))
        #expect(try ConfigStore(paths: box.paths).readRaw() == Data("{}".utf8))
    }
}
