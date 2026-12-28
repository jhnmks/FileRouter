import Foundation
import Testing

@testable import FileRouterCore

private let helper = "local.filerouter-app.helper"
/// Fake resolver: .md and .markdown share one type, .tf is unknown to macOS, .html is forbidden.
private func keyFor(_ ext: String) -> HandlerKey? {
    switch ext {
    case "": Desired.noExtensionKey
    case "md", "markdown": .type("net.daringfireball.markdown")
    case "txt", "text": .type("public.plain-text")
    case "html": nil
    default: .fileExtension(ext)
    }
}

@Suite struct DesiredTests {
    @Test func groupSetsAllItsExtensionsAndSharedTypesOnce() {
        let config = RouterConfig(groups: ["markdown": "dev.zed.Zed"])
        let d = Desired.build(config, helperBundleID: helper, keyFor: keyFor)
        #expect(d.handlers[.type("net.daringfireball.markdown")] == "dev.zed.Zed")
        #expect(d.extensions[.type("net.daringfireball.markdown")] == ["md", "markdown"])
        #expect(d.handlers[.fileExtension("mdx")] == "dev.zed.Zed")
    }

    @Test func overrideWinsOverGroup() {
        let config = RouterConfig(groups: ["markdown": "dev.zed.Zed"], overrides: ["md": "com.apple.TextEdit"])
        let d = Desired.build(config, helperBundleID: helper, keyFor: keyFor)
        #expect(d.handlers[.type("net.daringfireball.markdown")] == "com.apple.TextEdit")
    }

    @Test func notSetExtensionIsLeftToMacOS() {
        let config = RouterConfig(
            groups: ["config": "dev.zed.Zed"], overrides: ["tf": "com.example.app"], excluded: ["tf", "nomad"])
        let d = Desired.build(config, helperBundleID: helper, keyFor: keyFor)
        #expect(d.handlers[.fileExtension("tf")] == nil)
        #expect(d.handlers[.fileExtension("nomad")] == nil)
        #expect(d.handlers[.fileExtension("hcl")] == "dev.zed.Zed")
        let back = try? JSONDecoder().decode(RouterConfig.self, from: JSONEncoder().encode(config))
        #expect(back == config)
    }

    @Test func noExtensionGroupPointsPublicDataAtHelper() {
        let config = RouterConfig(groups: [Catalog.noExtensionID: "dev.zed.Zed"])
        let d = Desired.build(config, helperBundleID: helper, keyFor: keyFor)
        #expect(d.handlers == [Desired.noExtensionKey: helper])
        #expect(config.helperEditor == "dev.zed.Zed")
    }

    @Test func customExtensionsJoinTheirGroup() {
        let config = RouterConfig(groups: ["config": "dev.zed.Zed"], custom: ["config": ["nomad2"]])
        let d = Desired.build(config, helperBundleID: helper, keyFor: keyFor)
        #expect(d.handlers[.fileExtension("nomad2")] == "dev.zed.Zed")
    }

    /// Even with a key lookup that allows everything, a hand-edited config can't set the view-only
    /// category or its extensions (in any letter case).
    @Test func readOnlyGroupsAreNeverSet() {
        let config = RouterConfig(
            groups: ["installers": "com.example.app", "INSTALLERS": "com.example.app"],
            overrides: ["dmg": "com.example.app", "PKG": "com.example.app"],
            custom: ["installers": ["sparseimage2"]])
        let d = Desired.build(config, helperBundleID: helper, keyFor: { .fileExtension($0) })
        #expect(d.handlers.isEmpty)
        #expect(config.normalized().issues.count >= 4)
    }

    @Test func chosenAppsAreAlwaysWritten() {
        let config = RouterConfig(groups: ["text": "com.apple.TextEdit"])
        let d = Desired.build(config, helperBundleID: helper, keyFor: keyFor)
        let result = Desired.changes(current: [], desired: d, ownership: [:])
        #expect(result.changes.map(\.key) == [.fileExtension("log"), .type("public.plain-text")])
    }

    private let tf = HandlerKey.fileExtension("tf")
    private var ours: HandlerEntry { HandlerEntry.make(tf, roleAll: "dev.zed.zed") }
    private var original: HandlerEntry { HandlerEntry.make(tf, roleAll: "com.hashicorp.tool") }

    @Test func releaseGoesBackToTheStateBeforeFileRouterTookIt() {
        let own = [tf: Ownership(original: [original], written: [ours], extensions: ["tf"])]
        let result = Desired.changes(current: [ours], desired: DesiredState(), ownership: own)
        #expect(result.changes.count == 1)
        #expect(result.changes[0].after == [original])
        #expect(result.skippedReleases.isEmpty)
    }

    @Test func releaseWithNoEarlierEntryRemovesOurs() {
        let own = [tf: Ownership(original: [], written: [ours], extensions: ["tf"])]
        let result = Desired.changes(current: [ours], desired: DesiredState(), ownership: own)
        #expect(result.changes.first?.after == [])
    }

    /// Audit C6: another app's change since must survive a release.
    @Test func releaseLeavesAnotherAppsChangeAlone() {
        let finder = HandlerEntry.make(tf, roleAll: "com.other.editor")
        let own = [tf: Ownership(original: [original], written: [ours], extensions: ["tf"])]
        let result = Desired.changes(current: [finder], desired: DesiredState(), ownership: own)
        #expect(result.changes.isEmpty)
        #expect(result.skippedReleases == [tf])
    }

    /// Audit H1: the "before" is from when FileRouter took the type, not the oldest state ever seen.
    @Test func ownershipRemembersTheStateJustBeforeTakingOver() {
        let userChoice = HandlerEntry.make(tf, roleAll: "com.user.choice")
        var d = DesiredState()
        d.handlers[tf] = "dev.zed.zed"
        d.extensions[tf] = ["tf"]
        let after = Desired.ownershipAfter([:], current: [userChoice], desired: d)
        #expect(after[tf]?.original == [userChoice])
        #expect(after[tf]?.written == [ours])
        // Choosing another app later keeps that original.
        d.handlers[tf] = "com.microsoft.vscode"
        let later = Desired.ownershipAfter(after, current: [ours], desired: d)
        #expect(later[tf]?.original == [userChoice])
    }

    @Test func frozenKeysAreNotTouched() {
        var d = DesiredState()
        d.handlers[tf] = "com.gone.app"
        let own = [tf: Ownership(original: [original], written: [ours], extensions: ["tf"])]
        let result = Desired.changes(current: [ours], desired: d, ownership: own, frozen: [tf])
        #expect(result.changes.isEmpty)
        #expect(Desired.ownershipAfter(own, current: [ours], desired: d, frozen: [tf])[tf] == own[tf])
    }
}

@Suite struct CatalogTests {
    @Test func checkNormalizesAndRejects() {
        let c = RouterConfig()
        #expect(Catalog.check(" .Odin ", config: c) == .ok("odin"))
        #expect(Catalog.check("", config: c) == .empty)
        #expect(Catalog.check("a b", config: c) == .invalid)
        #expect(Catalog.check("html", config: c) == .forbidden(Catalog.forbiddenReason("html")!))
        #expect(Catalog.check("py", config: c) == .alreadyListed(groupTitle: "Source Code"))
        let withCustom = RouterConfig(custom: ["code": ["nim2"]])
        #expect(Catalog.check("nim2", config: withCustom) == .alreadyListed(groupTitle: "Source Code"))
    }

    @Test func groupsAvoidRiskyAndForbiddenTypes() {
        let all = Catalog.groups.flatMap(\.extensions)
        let settable = Catalog.groups.filter { !$0.isReadOnly }.flatMap(\.extensions)
        #expect(settable.allSatisfy { Catalog.forbiddenReason($0) == nil })
        #expect(all.filter { $0 == "ts" }.count == 1 && Catalog.smartRoutes["ts"] != nil)  // .ts only with content routing
        #expect(!all.contains("html"))
        #expect(Set(all).count == all.count)
    }

    @Test func configRoundTripsAllFields() throws {
        let c = RouterConfig(
            editor: "com.sublimetext.4", binaryAction: .editor, groups: ["code": "dev.zed.Zed"],
            overrides: ["md": "x"], custom: ["config": ["nomad2"]], excluded: ["key"])
        #expect(try JSONDecoder().decode(RouterConfig.self, from: JSONEncoder().encode(c)) == c)
    }
}
