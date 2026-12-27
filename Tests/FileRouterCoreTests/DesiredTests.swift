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

    @Test func readOnlyGroupsAreNeverSet() {
        let config = RouterConfig(groups: ["installers": "com.example.app"], overrides: ["dmg": "com.example.app"])
        let d = Desired.build(config, helperBundleID: helper, keyFor: { Catalog.forbiddenReason($0) == nil ? keyFor($0) : nil })
        #expect(d.handlers.isEmpty)
        #expect(Catalog.groups.filter(\.isReadOnly).allSatisfy { $0.extensions.allSatisfy { Catalog.forbiddenReason($0) != nil } })
    }

    @Test func alreadyEffectiveWithoutEntryIsSkipped() {
        let config = RouterConfig(groups: ["text": "com.apple.TextEdit"])
        let d = Desired.build(config, helperBundleID: helper, keyFor: keyFor)
        let changes = Desired.changes(current: [], desired: d, managedBefore: [], initial: [], isAlreadyEffective: { _, _ in true })
        #expect(changes.isEmpty)
        let forced = Desired.changes(current: [], desired: d, managedBefore: [], initial: [], isAlreadyEffective: { _, _ in false })
        #expect(forced.map(\.key) == [.fileExtension("log"), .type("public.plain-text")])
    }

    @Test func releasedKeyGoesBackToInitialEntries() {
        let original = HandlerEntry.make(.fileExtension("tf"), roleAll: "com.hashicorp.tool")
        let ours = HandlerEntry.make(.fileExtension("tf"), roleAll: "dev.zed.zed")
        let changes = Desired.changes(
            current: [ours], desired: DesiredState(), managedBefore: [.fileExtension("tf")],
            initial: [original], isAlreadyEffective: { _, _ in false })
        #expect(changes.count == 1)
        #expect(changes[0].after == [original])
    }

    @Test func releasedKeyWithNoInitialEntryIsRemoved() {
        let ours = HandlerEntry.make(.fileExtension("tf"), roleAll: "dev.zed.zed")
        let changes = Desired.changes(
            current: [ours], desired: DesiredState(), managedBefore: [.fileExtension("tf")],
            initial: [], isAlreadyEffective: { _, _ in false })
        #expect(changes.first?.after == [])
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
        #expect(!all.contains("ts"))
        #expect(!all.contains("html"))
        #expect(Set(all).count == all.count)
    }

    @Test func configRoundTripsAllFields() throws {
        let c = RouterConfig(binaryAction: .editor, groups: ["code": "dev.zed.Zed"], overrides: ["md": "x"], custom: ["config": ["nomad2"]])
        #expect(try JSONDecoder().decode(RouterConfig.self, from: JSONEncoder().encode(c)) == c)
    }
}
