import Foundation
import Testing

@testable import FileRouterCore

/// Review 2 (docs/audit-review-2.md): statuses after an upgrade, the Finder choice for .ts, and texts.
@Suite struct ReviewTwoCoreTests {
    let helper = "local.filerouter-app.helper"
    let tsKey = HandlerKey.type("public.mpeg-2-transport-stream")
    let jsonKey = HandlerKey.type("public.json")

    var keys: @Sendable (String) -> HandlerKey? {
        { ext in
            switch ext {
            case "": .type("public.data")
            case "ts": .type("public.mpeg-2-transport-stream")
            case "json": .type("public.json")
            case "py": .type("public.python-script")
            case "yml", "yaml": .type("public.yaml")
            default: .fileExtension(ext)
            }
        }
    }

    func owned(_ key: HandlerKey, _ app: String, _ exts: [String]) -> Ownership {
        Ownership(original: [], written: [HandlerEntry.make(key, roleAll: app)], extensions: exts)
    }

    /// M12: after `brew upgrade` put every type back, the kept choices are "not applied yet",
    /// not "taken over by another app".
    @Test func afterAnUpgradeChoicesArePending() {
        let c = RouterConfig(groups: ["code": "dev.zed.Zed", "config": "dev.zed.Zed"])
        let ctx = StatusContext(
            draft: c, saved: c, actual: ["json": "com.apple.textedit", "ts": "com.colliderli.iina"],
            helperBundleID: helper, applied: [:], keyFor: keys)
        #expect(ctx.status(of: "json") == .pending(now: "com.apple.textedit", chosen: "dev.zed.Zed"))
        #expect(ctx.status(of: "ts") == .pending(now: "com.colliderli.iina", chosen: "dev.zed.Zed"))
    }

    /// M12: .ts set straight to Zed by 1.2 is "not applied yet" in 1.3, never "Opens in Zed, not Zed".
    @Test func tsFrom12IsPending() {
        let c = RouterConfig(groups: ["code": "dev.zed.Zed"])
        let ctx = StatusContext(
            draft: c, saved: c, actual: ["ts": "dev.zed.zed"], helperBundleID: helper,
            applied: [tsKey: owned(tsKey, "dev.zed.Zed", ["ts"])], keyFor: keys)
        #expect(ctx.status(of: "ts") == .pending(now: "dev.zed.zed", chosen: "dev.zed.Zed"))
    }

    /// Applied and in effect still reads as before; taken over still reads as drift.
    @Test func appliedTypesStillMatchOrDrift() {
        let c = RouterConfig(groups: ["config": "dev.zed.Zed"])
        let applied = [jsonKey: owned(jsonKey, "dev.zed.Zed", ["json"])]
        let ok = StatusContext(draft: c, saved: c, actual: ["json": "dev.zed.zed"], helperBundleID: helper, applied: applied, keyFor: keys)
        #expect(ok.status(of: "json") == .matches(chosen: "dev.zed.Zed"))
        let taken = StatusContext(draft: c, saved: c, actual: ["json": "com.other"], helperBundleID: helper, applied: applied, keyFor: keys)
        #expect(taken.status(of: "json") == .drift(now: "com.other", chosen: "dev.zed.Zed"))
        // Managed but no longer chosen: going back.
        let released = StatusContext(
            draft: RouterConfig(), saved: c, actual: ["json": "dev.zed.zed"], helperBundleID: helper, applied: applied, keyFor: keys)
        #expect(released.status(of: "json") == .releasing(now: "dev.zed.zed"))
    }

    /// M7: the plan leaves .ts alone when the Source Code app is missing, and the status says so.
    @Test func missingSourceCodeAppIsShown() {
        let c = RouterConfig(groups: ["code": "gone.app"])
        let ctx = StatusContext(
            draft: c, saved: c, actual: ["ts": "com.colliderli.iina"], helperBundleID: helper, frozen: [tsKey],
            applied: [:], keyFor: keys)
        #expect(ctx.status(of: "ts") == .appMissing(chosen: "gone.app"))
    }

    /// L7: a change through the helper shows where files end up, never the helper itself.
    @Test func summaryNeverShowsTheHelper() {
        let change = Change(key: .type("public.data"), before: [], after: [HandlerEntry.make(.type("public.data"), roleAll: helper)])
        let s = ChangeSummary.make(
            change, extensions: [""], actual: [:], isRelease: false, helperBundleID: helper, helperEditor: nil)
        #expect(s.to == nil)
        let zed = ChangeSummary.make(
            change, extensions: [""], actual: [:], isRelease: false, helperBundleID: helper, helperEditor: "dev.zed.Zed")
        #expect(zed.to == "dev.zed.Zed")
    }

    /// B3: one answer to "where does the helper send these files?"
    @Test func helperTarget() {
        let c = RouterConfig(groups: ["code": "dev.zed.Zed", "no-extension": "com.sublimetext.4"])
        #expect(Desired.helperTarget(for: ["ts"], in: c) == "dev.zed.Zed")
        #expect(Desired.helperTarget(for: [""], in: c) == "com.sublimetext.4")
        #expect(Desired.helperTarget(for: [""], in: RouterConfig()) == nil)
    }

    // MARK: Finder choice (owner decision D3, review 2 M4, M6)

    @Test func typeScriptChoiceSetsSourceCodeAndKeepsTheCheck() {
        var c = RouterConfig(groups: ["code": "dev.zed.Zed"], overrides: ["ts": "com.other"])
        FinderChoice.apply(&c, ext: "ts", groupID: "code", addTo: nil, app: "com.microsoft.VSCode", scope: .typescript, keyFor: keys)
        #expect(c.groups["code"] == "com.microsoft.VSCode")
        #expect(c.overrides["ts"] == nil)
        let d = Desired.build(c, helperBundleID: helper, keyFor: keys)
        #expect(d.handlers[tsKey] == helper)
    }

    @Test func videoChoiceSetsTheVideoApp() {
        var c = RouterConfig(groups: ["code": "dev.zed.Zed"])
        FinderChoice.apply(&c, ext: "ts", groupID: "code", addTo: nil, app: "com.colliderli.iina", scope: .video, keyFor: keys)
        #expect(c.groups["video"] == "com.colliderli.iina")
        #expect(c.groups["code"] == "dev.zed.Zed")
        #expect(Desired.build(c, helperBundleID: helper, keyFor: keys).handlers[tsKey] == helper)
    }

    @Test func everyTsFileGetsOneApp() {
        var c = RouterConfig(groups: ["code": "dev.zed.Zed"])
        FinderChoice.apply(&c, ext: "ts", groupID: "code", addTo: nil, app: "com.colliderli.iina", scope: .everyFile, keyFor: keys)
        #expect(c.overrides["ts"] == "com.colliderli.iina")
        #expect(Desired.build(c, helperBundleID: helper, keyFor: keys).handlers[tsKey] == "com.colliderli.iina")
    }

    @Test func otherKindsGetTheirOwnAppAndLinkedOnes() {
        var c = RouterConfig()
        FinderChoice.apply(&c, ext: "yml", groupID: "config", addTo: nil, app: "dev.zed.Zed", scope: .kind, keyFor: keys)
        #expect(c.overrides["yml"] == "dev.zed.Zed")
        #expect(c.overrides["yaml"] == "dev.zed.Zed")
        var n = RouterConfig()
        FinderChoice.apply(&n, ext: "odin", groupID: nil, addTo: "code", app: "dev.zed.Zed", scope: .kind, keyFor: keys)
        #expect(n.custom["code"] == ["odin"])
        var noExt = RouterConfig()
        FinderChoice.apply(&noExt, ext: "", groupID: "no-extension", addTo: nil, app: "dev.zed.Zed", scope: .kind, keyFor: keys)
        #expect(noExt.groups["no-extension"] == "dev.zed.Zed")
    }

    /// L20: .ts added by hand to another category before 1.3 is pointed out.
    @Test func tsAddedToASecondCategoryIsPointedOut() {
        let c = RouterConfig(groups: ["code": "dev.zed.Zed"], custom: ["video": ["ts"]])
        #expect(c.normalized().issues.contains { $0.hasPrefix(".ts is added to Video") })
    }
}
