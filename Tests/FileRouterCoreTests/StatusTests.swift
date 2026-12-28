import Foundation
import Testing

@testable import FileRouterCore

private let helper = "local.filerouter-app.helper"
/// .md and .markdown share one type; everything else is keyed by extension.
private let keyFor: @Sendable (String) -> HandlerKey? = { ext in
    switch ext {
    case "": Desired.noExtensionKey
    case "md", "markdown": .type("net.daringfireball.markdown")
    default: .fileExtension(ext)
    }
}

private func ctx(
    draft: RouterConfig, saved: RouterConfig, actual: [String: String], missing: Set<String> = []
) -> StatusContext {
    StatusContext(draft: draft, saved: saved, actual: actual, helperBundleID: helper, missingApps: missing, keyFor: keyFor)
}

@Suite struct StatusTests {
    let zed = RouterConfig(groups: ["markdown": "dev.zed.Zed"])

    @Test func matchesPendingDriftAndUnmanaged() {
        #expect(ctx(draft: zed, saved: zed, actual: ["md": "dev.zed.zed"]).status(of: "md") == .matches(chosen: "dev.zed.Zed"))
        #expect(ctx(draft: zed, saved: RouterConfig(), actual: ["md": "x"]).status(of: "md") == .pending(now: "x", chosen: "dev.zed.Zed"))
        #expect(ctx(draft: zed, saved: zed, actual: ["md": "x"]).status(of: "md") == .drift(now: "x", chosen: "dev.zed.Zed"))
        #expect(ctx(draft: RouterConfig(), saved: RouterConfig(), actual: ["md": "x"]).status(of: "md") == .unmanaged(now: "x"))
    }

    /// Audit M8.
    @Test func notSetOnAnAppliedTypeIsReleasing() {
        #expect(ctx(draft: RouterConfig(), saved: zed, actual: ["md": "dev.zed.zed"]).status(of: "md") == .releasing(now: "dev.zed.zed"))
    }

    /// Audit H7: a new editor for files without an extension is pending, not already applied.
    @Test func newEditorForFilesWithoutExtensionIsPending() {
        let saved = RouterConfig(groups: [Catalog.noExtensionID: "dev.zed.Zed"])
        let draft = RouterConfig(groups: [Catalog.noExtensionID: "com.apple.TextEdit"])
        let c = ctx(draft: draft, saved: saved, actual: ["": helper])
        #expect(c.status(of: "") == .pending(now: helper, chosen: "com.apple.TextEdit"))
        #expect(ctx(draft: saved, saved: saved, actual: ["": helper]).status(of: "") == .matches(chosen: "dev.zed.Zed"))
    }

    /// Audit M7: a new extension in an applied category is pending until applied.
    @Test func newExtensionInAppliedCategoryIsPending() {
        let draft = RouterConfig(groups: ["markdown": "dev.zed.Zed"], custom: ["markdown": ["mdown"]])
        #expect(ctx(draft: draft, saved: zed, actual: ["mdown": "x"]).status(of: "mdown") == .pending(now: "x", chosen: "dev.zed.Zed"))
    }

    /// Audit M10.
    @Test func missingAppIsReported() {
        let c = ctx(draft: zed, saved: zed, actual: ["md": "x"], missing: ["dev.zed.zed"])
        #expect(c.status(of: "md") == .appMissing(chosen: "dev.zed.Zed"))
    }

    /// Audit H6: linked extensions share one status because they share one type.
    @Test func linkedExtensionsAgree() {
        let draft = RouterConfig(groups: ["markdown": "dev.zed.Zed"], overrides: ["md": "com.typora", "markdown": "com.typora"])
        let c = ctx(draft: draft, saved: zed, actual: ["md": "dev.zed.zed", "markdown": "dev.zed.zed"])
        #expect(c.status(of: "md") == c.status(of: "markdown"))
    }
}

@Suite struct LinkingTests {
    @Test func siblingsShareAType() {
        let config = RouterConfig()
        #expect(Linking.siblings(of: "md", in: config, keyFor: keyFor) == ["markdown"])
        #expect(Linking.siblings(of: "rst", in: config, keyFor: keyFor).isEmpty)
    }

    @Test func conflictingChoicesAreReported() {
        let config = RouterConfig(overrides: ["md": "com.typora"], excluded: ["markdown"])
        #expect(Linking.conflicts(in: config, keyFor: keyFor).count == 1)
        #expect(Linking.conflicts(in: RouterConfig(), keyFor: keyFor).isEmpty)
    }

    @Test func sameTypeInAnotherCategoryIsFound() {
        // Pretend .txtx is plain text like .txt (Plain Text category) and is being added to Code.
        let keys: (String) -> HandlerKey? = { ["txt", "txtx"].contains($0) ? .type("public.plain-text") : .fileExtension($0) }
        let found = Linking.otherCategory(sharing: "txtx", adding: "code", in: RouterConfig(), keyFor: keys)
        #expect(found?.ext == "txt")
        #expect(found?.group.id == "text")
    }
}

@Suite struct ChangeSummaryTests {
    let key = HandlerKey.type("public.c-plus-plus-source")

    /// Audit M11: describe from an extension that actually changes, and ignore case.
    @Test func lockInSwitchAndRelease() {
        let set = Change(key: key, before: [], after: [HandlerEntry.make(key, roleAll: "dev.zed.Zed")])
        let lock = ChangeSummary.make(set, extensions: ["cpp", "cxx"], actual: ["cpp": "dev.zed.zed", "cxx": "dev.zed.zed"],
                                      isRelease: false, helperBundleID: helper, helperEditor: nil)
        #expect(lock.kind == .lockIn)
        let sw = ChangeSummary.make(set, extensions: ["cpp", "cxx"], actual: ["cpp": "dev.zed.zed", "cxx": "com.apple.textedit"],
                                    isRelease: false, helperBundleID: helper, helperEditor: nil)
        #expect(sw.kind == .switchApp)
        #expect(sw.from == "com.apple.textedit")
        let rel = ChangeSummary.make(Change(key: key, before: set.after, after: []), extensions: ["cpp"],
                                     actual: ["cpp": "dev.zed.zed"], isRelease: true, helperBundleID: helper, helperEditor: nil)
        #expect(rel.kind == .release)
        #expect(rel.to == nil)
    }
}

/// Roadmap 4: .ts is TypeScript and MPEG video; the helper decides per file.
@Suite struct SmartRouteTests {
    private let tsKey = HandlerKey.type("public.mpeg-2-transport-stream")
    private var keys: @Sendable (String) -> HandlerKey? {
        let ts = tsKey
        return { $0 == "ts" ? ts : ($0.isEmpty ? Desired.noExtensionKey : .fileExtension($0)) }
    }

    @Test func tsGoesToTheHelperWhenSourceCodeHasAnApp() {
        let d = Desired.build(RouterConfig(groups: ["code": "dev.zed.Zed"]), helperBundleID: helper, keyFor: keys)
        #expect(d.handlers[tsKey] == helper)
        #expect(d.handlers[.fileExtension("py")] == "dev.zed.Zed")
    }

    @Test func ownAppForTsSkipsTheHelper() {
        let config = RouterConfig(groups: ["code": "dev.zed.Zed"], overrides: ["ts": "com.microsoft.VSCode"])
        let d = Desired.build(config, helperBundleID: helper, keyFor: keys)
        #expect(d.handlers[tsKey] == "com.microsoft.VSCode")
    }

    @Test func otherExtensionsNeverGoToTheHelper() {
        let config = RouterConfig(groups: ["code": "dev.zed.Zed"], overrides: ["py": helper])
        let d = Desired.build(config, helperBundleID: helper, keyFor: keys)
        #expect(d.handlers[.fileExtension("py")] == nil)
    }

    @Test func statusShowsTheSourceCodeAppAndNoticesAVideoAppChange() {
        let saved = RouterConfig(groups: ["code": "dev.zed.Zed", "video": "com.colliderli.iina"])
        var draft = saved
        let c1 = StatusContext(draft: draft, saved: saved, actual: ["ts": helper], helperBundleID: helper, keyFor: keys)
        #expect(c1.status(of: "ts") == .matches(chosen: "dev.zed.Zed"))
        draft.groups["video"] = "com.apple.QuickTimePlayerX"
        let c2 = StatusContext(draft: draft, saved: saved, actual: ["ts": helper], helperBundleID: helper, keyFor: keys)
        #expect(c2.status(of: "ts") == .pending(now: helper, chosen: "dev.zed.Zed"))
    }

    @Test func routerSendsVideoAndTextToTheirApps() {
        let route = Catalog.smartRoutes["ts"]!
        let r = Router(config: RouterConfig(groups: ["code": "dev.zed.Zed", "video": "com.colliderli.iina"]), helperBundleID: helper)
        let all: (String) -> Bool = { _ in true }
        #expect(r.decideSmart(route, isVideo: true, systemVideoApp: "v", systemTextApp: "t", isInstalled: all)
            == .open(bundleID: "com.colliderli.iina", reason: .video))
        #expect(r.decideSmart(route, isVideo: false, systemVideoApp: "v", systemTextApp: "t", isInstalled: all)
            == .open(bundleID: "dev.zed.Zed", reason: .code))
        let noVideo = Router(config: RouterConfig(groups: ["code": "dev.zed.Zed"]), helperBundleID: helper)
        #expect(noVideo.decideSmart(route, isVideo: true, systemVideoApp: "com.apple.QuickTimePlayerX", systemTextApp: "t", isInstalled: all)
            == .open(bundleID: "com.apple.QuickTimePlayerX", reason: .video))
    }

    @Test func transportStreamDetection() {
        var ts = [UInt8](repeating: 0xFF, count: 188 * 6)
        for i in stride(from: 0, to: ts.count, by: 188) { ts[i] = 0x47 }
        #expect(Sniffer.isMPEGTransportStream(Data(ts)))
        var m2ts = [UInt8](repeating: 0xFF, count: 192 * 6)
        for i in stride(from: 4, to: m2ts.count, by: 192) { m2ts[i] = 0x47 }
        #expect(Sniffer.isMPEGTransportStream(Data(m2ts)))
        let typescript = Data("import { x } from './y'\nexport const z: number = 1\n".utf8)
        #expect(!Sniffer.isMPEGTransportStream(typescript))
        #expect(!Sniffer.isMPEGTransportStream(Data("G".utf8)))
    }
}
