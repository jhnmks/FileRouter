import Foundation
import Testing

@testable import FileRouterCore

private let helper = "local.filerouter-app.helper"
private let textEdit = RouterConfig.fallbackEditor

/// A transport stream: a 0x47 sync byte at each packet start, pseudo-random bytes elsewhere.
private func stream(packet: Int, count: Int, syncOffset: Int = 0, seed: UInt64 = 1) -> [UInt8] {
    var rng = SeededGenerator(seed: seed)
    var bytes = (0..<(packet * count)).map { _ in UInt8.random(in: 0...255, using: &rng) }
    for i in stride(from: syncOffset, to: bytes.count, by: packet) { bytes[i] = 0x47 }
    return bytes
}

/// Null packets (PID 0x1FFF) full of 0xFF filler, as many recordings start with.
private func nullPackets(count: Int) -> [UInt8] {
    (0..<count).flatMap { _ in [0x47, 0x1F, 0xFF, 0x10] + [UInt8](repeating: 0xFF, count: 184) }
}

/// Roadmap 4 and review 2 H8: the helper's per-file choice for .ts.
@Suite struct SmartRoutingTests {
    let route = Catalog.smartRoutes["ts"]!
    let all: (String) -> Bool = { _ in true }

    private func router(_ groups: [String: String], binary: BinaryAction = .reveal, systemText: String = "com.example.PlainText") -> Router {
        Router(config: RouterConfig(binaryAction: binary, groups: groups), helperBundleID: helper, systemTextEditor: systemText)
    }

    @Test func routerSendsVideoAndTextToTheirApps() {
        let r = router(["code": "dev.zed.Zed", "video": "com.colliderli.iina"])
        #expect(r.decideSmart(route, kind: .binary, isVideo: true, originalVideoApp: { "o" }, systemVideoApp: { "v" }, isInstalled: all)
            == .open(bundleID: "com.colliderli.iina", reason: .video))
        #expect(r.decideSmart(route, kind: .text, isVideo: false, originalVideoApp: { "o" }, systemVideoApp: { "v" }, isInstalled: all)
            == .open(bundleID: "dev.zed.Zed", reason: .code))
        let noVideo = router(["code": "dev.zed.Zed"])
        #expect(noVideo.decideSmart(route, kind: .binary, isVideo: true, originalVideoApp: { nil },
                                    systemVideoApp: { "com.apple.QuickTimePlayerX" }, isInstalled: all)
            == .open(bundleID: "com.apple.QuickTimePlayerX", reason: .video))
    }

    /// H8: a missing Video app falls back to the original .ts app, then macOS's movie app, then
    /// Finder. Never TextEdit, even when TextEdit is installed.
    @Test func missingVideoAppNeverFallsBackToTextEdit() {
        let r = router(["code": "dev.zed.Zed", "video": "gone.player"])
        let installed: (String) -> Bool = { $0 != "gone.player" }
        func video(original: String?, system: String?, installed: (String) -> Bool) -> RouteDecision {
            r.decideSmart(route, kind: .binary, isVideo: true, originalVideoApp: { original }, systemVideoApp: { system },
                          isInstalled: installed)
        }
        #expect(video(original: "com.colliderli.iina", system: "com.apple.QuickTimePlayerX", installed: installed)
            == .open(bundleID: "com.colliderli.iina", reason: .videoAppMissing))
        #expect(video(original: nil, system: "com.apple.QuickTimePlayerX", installed: installed)
            == .open(bundleID: "com.apple.QuickTimePlayerX", reason: .videoAppMissing))
        #expect(video(original: nil, system: nil, installed: installed) == .reveal(reason: .noApp))
        // Original app uninstalled too: next in line.
        #expect(video(original: "com.colliderli.iina", system: "com.apple.QuickTimePlayerX", installed: { $0 != "gone.player" && $0 != "com.colliderli.iina" })
            == .open(bundleID: "com.apple.QuickTimePlayerX", reason: .videoAppMissing))
        // Text editors and the helper are skipped as video fallbacks.
        #expect(video(original: textEdit, system: "dev.zed.zed", installed: installed) == .reveal(reason: .noApp))
        #expect(video(original: "Local.FileRouter-App.Helper", system: nil, installed: installed) == .reveal(reason: .noApp))
    }

    @Test func videoFallbacksAreLookedUpOnlyWhenNeeded() {
        var lookups = 0
        let r = router(["code": "dev.zed.Zed", "video": "com.colliderli.iina"])
        _ = r.decideSmart(route, kind: .binary, isVideo: true, originalVideoApp: { lookups += 1; return nil },
                          systemVideoApp: { lookups += 1; return nil }, isInstalled: all)
        _ = r.decideSmart(route, kind: .text, isVideo: false, originalVideoApp: { lookups += 1; return nil },
                          systemVideoApp: { lookups += 1; return nil }, isInstalled: all)
        #expect(lookups == 0)
    }

    @Test func helperAsVideoAppIsRefused() {
        let r = router(["code": "dev.zed.Zed", "video": helper])
        #expect(r.decideSmart(route, kind: .binary, isVideo: true, originalVideoApp: { "o" }, systemVideoApp: { "v" }, isInstalled: all)
            == .reveal(reason: .loopGuard))
    }

    /// D4: a .ts that is neither text nor video, or can't be read, follows "Files that aren't text".
    @Test(arguments: [ContentKind.binary, .unreadable])
    func notTextNotVideoFollowsBinaryAction(_ kind: ContentKind) {
        func decide(_ action: BinaryAction, groups: [String: String] = ["code": "dev.zed.Zed", "video": "com.colliderli.iina"]) -> RouteDecision {
            router(groups, binary: action).decideSmart(
                route, kind: kind, isVideo: false, originalVideoApp: { "o" }, systemVideoApp: { "v" }, isInstalled: all)
        }
        #expect(decide(.reveal) == .reveal(reason: .binary))
        #expect(decide(.editor) == .open(bundleID: "dev.zed.Zed", reason: .binary))
        #expect(decide(.editor, groups: ["video": "com.colliderli.iina"]) == .open(bundleID: "com.example.PlainText", reason: .binary))
        #expect(decide(.original) == .open(bundleID: textEdit, reason: .binary))
    }

    @Test func missingSourceCodeAppFallsBackToPlainTextAppThenTextEdit() {
        let r = router(["code": "gone.editor"])
        let text: ((String) -> Bool) -> RouteDecision = {
            r.decideSmart(route, kind: .text, isVideo: false, originalVideoApp: { nil }, systemVideoApp: { nil }, isInstalled: $0)
        }
        #expect(text { $0 != "gone.editor" } == .open(bundleID: "com.example.PlainText", reason: .editorMissing))
        #expect(text { $0 == textEdit } == .open(bundleID: textEdit, reason: .editorMissing))
    }
}

@Suite struct TransportStreamTests {
    @Test func transportStreamDetection() {
        #expect(Sniffer.isMPEGTransportStream(Data(stream(packet: 188, count: 40))))
        #expect(Sniffer.isMPEGTransportStream(Data(stream(packet: 192, count: 40, syncOffset: 4))))
        #expect(Sniffer.isMPEGTransportStream(Data(nullPackets(count: 40))))
        let typescript = Data("import { x } from './y'\nexport const z: number = 1\n".utf8)
        #expect(!Sniffer.isMPEGTransportStream(typescript))
        #expect(!Sniffer.isMPEGTransportStream(Data("G".utf8)))
    }

    /// H8: a recording cut mid-packet has its first sync byte anywhere in the first packet.
    @Test func streamStartingMidPacketIsVideo() {
        #expect(Sniffer.isMPEGTransportStream(Data(stream(packet: 188, count: 40).dropFirst(50))))
        #expect(Sniffer.isMPEGTransportStream(Data(stream(packet: 192, count: 40, syncOffset: 4, seed: 2).dropFirst(150))))
        #expect(Sniffer.isMPEGTransportStream(Data((nullPackets(count: 5) + stream(packet: 188, count: 40, seed: 3)).dropFirst(187))))
    }

    @Test func randomBinaryIsNotVideo() {
        var rng = SeededGenerator(seed: 9)
        for _ in 0..<50 {
            let noise = (0..<8192).map { _ in UInt8.random(in: 0...255, using: &rng) }
            #expect(!Sniffer.isMPEGTransportStream(Data(noise)))
        }
    }

    /// H8: TypeScript full of `G`s, even lined up 188 bytes apart, is not video.
    @Test func typeScriptWithManyGsIsNotVideo() {
        #expect(!Sniffer.isMPEGTransportStream(Data(String(repeating: "G", count: 8192).utf8)))
        let line = "const GG = 'GGGGGGGG'; // G\n"
        var text = [UInt8](String(repeating: line, count: 400).utf8)
        for i in stride(from: 17, to: text.count, by: 188) { text[i] = 0x47 }
        #expect(!Sniffer.isMPEGTransportStream(Data(text)))
        // UTF-16 text: zero bytes don't hide that it's text.
        var utf16 = String(repeating: "GGGG let G = 1;\n", count: 300).utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
        for i in stride(from: 0, to: utf16.count, by: 188) { utf16[i] = 0x47 }
        #expect(!Sniffer.isMPEGTransportStream(Data(utf16)))
    }

    @Test func tooFewPacketsAreNotVideo() {
        #expect(!Sniffer.isMPEGTransportStream(Data(stream(packet: 188, count: 4))))
    }
}
