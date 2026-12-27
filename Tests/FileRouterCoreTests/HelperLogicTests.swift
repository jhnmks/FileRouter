import Foundation
import Testing

@testable import FileRouterCore

@Suite struct SnifferTests {
    private func kind(_ bytes: [UInt8], limit: Int = Sniffer.defaultLimit) -> ContentKind {
        Sniffer.classify(Data(bytes.prefix(limit)), limit: limit)
    }

    @Test func emptyIsText() { #expect(kind([]) == .text) }

    @Test func asciiAndUTF8AreText() {
        #expect(kind(Array("export PATH=$HOME/bin\n".utf8)) == .text)
        #expect(kind(Array("Καλημέρα κόσμε\n".utf8)) == .text)
    }

    @Test func greekCutAtLimitIsText() {
        // 1 ASCII byte + 2-byte Greek letters: the 8192-byte cut lands mid-character.
        let bytes = Array(("x" + String(repeating: "α", count: 5000)).utf8)
        #expect(bytes.count > Sniffer.defaultLimit)
        #expect(kind(bytes) == .text)
    }

    @Test func invalidUTF8NotAtLimitIsNotTrimmed() {
        // Short file ending in a broken sequence and full of controls: binary, not "cut text".
        #expect(kind([0x01, 0x02, 0x03, 0xCE]) == .binary)
    }

    @Test func utf16AndUTF32WithBOMAreText() {
        let utf16: [UInt8] = [0xFF, 0xFE] + "hi".utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
        #expect(kind(utf16) == .text)
        #expect(kind([0xFE, 0xFF, 0x00, 0x68]) == .text)
        #expect(kind([0x00, 0x00, 0xFE, 0xFF, 0x00, 0x00, 0x00, 0x68]) == .text)
        #expect(kind([0xEF, 0xBB, 0xBF] + Array("bom".utf8)) == .text)
    }

    @Test func pngIsBinary() {
        let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D, 0x49, 0x48, 0x44, 0x52]
        #expect(kind(png) == .binary)
    }

    @Test func windows1253GreekIsText() {
        // "Καλημέρα\r\n" in Windows-1253: high bytes, not valid UTF-8, no controls.
        let greek: [UInt8] = [0xCA, 0xE1, 0xEB, 0xE7, 0xEC, 0xDD, 0xF1, 0xE1, 0x0D, 0x0A]
        #expect(String(validating: greek, as: UTF8.self) == nil)
        #expect(kind(greek) == .text)
    }

    @Test func ansiColouredLogIsText() {
        #expect(kind(Array("\u{1B}[31mERROR\u{1B}[0m disk full\n".utf8)) == .text)
    }

    @Test func noisyBytesWithoutZerosAreBinary() {
        var rng = SystemRandomNumberGenerator()
        let noise = (0..<4096).map { _ in UInt8.random(in: 1...255, using: &rng) }
        #expect(kind(noise) == .binary)
    }
}

@Suite struct RouterTests {
    let helper = "local.filerouter-app.helper"
    let all: (String) -> Bool = { _ in true }

    @Test func textGoesToEditor() {
        let r = Router(config: RouterConfig(), helperBundleID: helper)
        #expect(r.decide(.text, isInstalled: all) == .open(bundleID: "dev.zed.Zed", reason: .editor))
        #expect(r.decide(.unreadable, isInstalled: all) == .open(bundleID: "dev.zed.Zed", reason: .editor))
    }

    @Test func binaryFollowsAction() {
        let reveal = Router(config: RouterConfig(), helperBundleID: helper)
        #expect(reveal.decide(.binary, isInstalled: all) == .reveal(reason: .binary))
        let editor = Router(config: RouterConfig(binaryAction: .editor), helperBundleID: helper)
        #expect(editor.decide(.binary, isInstalled: all) == .open(bundleID: "dev.zed.Zed", reason: .binary))
        let original = Router(config: RouterConfig(binaryAction: .original), helperBundleID: helper, originalApp: "com.apple.Preview")
        #expect(original.decide(.binary, isInstalled: all) == .open(bundleID: "com.apple.Preview", reason: .binary))
    }

    @Test func missingEditorFallsBackToTextEdit() {
        let r = Router(config: RouterConfig(editor: "com.example.gone"), helperBundleID: helper)
        let decision = r.decide(.text) { $0 == RouterConfig.fallbackEditor }
        #expect(decision == .open(bundleID: RouterConfig.fallbackEditor, reason: .editorMissing))
    }

    @Test func nothingInstalledReveals() {
        let r = Router(config: RouterConfig(), helperBundleID: helper)
        #expect(r.decide(.text) { _ in false } == .reveal(reason: .noApp))
    }

    @Test func helperAsEditorIsRefusedCaseInsensitively() {
        let r = Router(config: RouterConfig(editor: "Local.FileRouter-App.Helper"), helperBundleID: helper)
        #expect(r.decide(.text, isInstalled: all) == .reveal(reason: .loopGuard))
    }

    @Test func configDecodesWithDefaultsAndUnknownKeys() throws {
        let json = #"{"editor": "com.sublimetext.4", "futureSetting": {"x": 1}}"#
        let c = try JSONDecoder().decode(RouterConfig.self, from: Data(json.utf8))
        #expect(c == RouterConfig(editor: "com.sublimetext.4"))
        #expect(try JSONDecoder().decode(RouterConfig.self, from: Data("{}".utf8)) == RouterConfig())
    }
}
