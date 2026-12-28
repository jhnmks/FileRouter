import Foundation
import Testing

@testable import FileRouterCore

private func typeEntry(_ type: String, _ app: String, extra: [String: PlistValue] = [:]) -> HandlerEntry {
    var raw: [String: PlistValue] = [LSKeys.contentType: .string(type), LSKeys.roleAll: .string(app)]
    raw.merge(extra) { _, b in b }
    return HandlerEntry(raw: raw)
}

private let scheme = HandlerEntry(raw: ["LSHandlerURLScheme": .string("https"), LSKeys.roleAll: .string("com.apple.safari")])
private let css = typeEntry("public.css", "dev.zed.zed", extra: ["LSHandlerModificationDate": .real(1.5)])
private let base = [scheme, css, typeEntry("public.png", "com.apple.preview")]

@Suite struct HandlerKeyTests {
    @Test func keysAreCaseInsensitive() {
        #expect(typeEntry("Public.Data", "x").key == .type("public.data"))
        let tag = HandlerEntry.make(.fileExtension("TF"), roleAll: "Dev.Zed.Zed")
        #expect(tag.key == .fileExtension("tf"))
        #expect(tag.roleAll == "dev.zed.zed")
    }

    @Test func schemeEntriesAreUnmanaged() {
        #expect(scheme.key == nil)
    }

    @Test func madeEntryHasTestedShape() {
        let e = HandlerEntry.make(.type("public.data"), roleAll: "local.filerouter-app.helper")
        #expect(e.raw[LSKeys.preferredVersions] == .dict([LSKeys.roleAll: .string("-")]))
    }
}

@Suite struct PlannerTests {
    @Test func addsNewExtensionAtEndAndKeepsEverythingElse() throws {
        let changes = Planner.plan(current: base, desired: [.fileExtension("tf"): "dev.zed.zed"])
        #expect(changes.count == 1)
        #expect(changes[0].before.isEmpty)
        let next = try Planner.applying(changes, to: base)
        #expect(Array(next.prefix(3)) == base)
        #expect(next.last?.key == .fileExtension("tf"))
    }

    @Test func noChangeWhenAlreadySetIgnoringCase() {
        let changes = Planner.plan(current: base, desired: [.type("public.css"): "Dev.Zed.Zed"])
        #expect(changes.isEmpty)
    }

    @Test func replacesAllDuplicatesInPlaceOfFirst() throws {
        let dupes = [css, scheme, typeEntry("public.css", "com.apple.textedit")]
        let changes = Planner.plan(current: dupes, desired: [.type("public.css"): "com.microsoft.vscode"])
        #expect(changes[0].before.count == 2)
        let next = try Planner.applying(changes, to: dupes)
        #expect(next.count == 2)
        #expect(next[0].roleAll == "com.microsoft.vscode")
        #expect(next[1] == scheme)
    }

    @Test func removeDeletesEntries() throws {
        let changes = Planner.plan(current: base, desired: [.type("public.css"): String?.none])
        let next = try Planner.applying(changes, to: base)
        #expect(next == [scheme, base[2]])
    }

    @Test func staleBeforeIsRejected() {
        let changes = Planner.plan(current: base, desired: [.type("public.css"): "x"])
        let moved = [scheme, typeEntry("public.css", "com.apple.dt.xcode")]
        #expect(throws: PlanError.stale(.type("public.css"))) {
            try Planner.applying(changes, to: moved)
        }
    }

    @Test func applyThenInverseRestoresExactly() throws {
        let changes = Planner.plan(current: base, desired: [
            .type("public.css"): "com.microsoft.vscode",
            .fileExtension("tf"): "dev.zed.zed",
        ])
        let next = try Planner.applying(changes, to: base)
        let undo = Undo.plan(reverting: changes, current: next)
        #expect(undo.conflicts.isEmpty)
        let back = try Planner.applying(undo.changes, to: next)
        #expect(back == base)  // raw extras (modification date) come back too
    }
}

@Suite struct UndoTests {
    @Test func revertsOnlyKeysStillOurs() throws {
        // Monday: .yaml and .tf to Zed.
        let monday = Planner.plan(current: base, desired: [
            .type("public.yaml"): "dev.zed.zed",
            .fileExtension("tf"): "dev.zed.zed",
        ])
        var now = try Planner.applying(monday, to: base)
        // Tuesday: Xcode takes .yaml.
        now = try Planner.applying(Planner.plan(current: now, desired: [.type("public.yaml"): "com.apple.dt.xcode"]), to: now)

        let undo = Undo.plan(reverting: monday, current: now)
        #expect(undo.changes.map(\.key) == [.fileExtension("tf")])
        #expect(undo.conflicts.map(\.key) == [.type("public.yaml")])

        let after = try Planner.applying(undo.changes, to: now)
        #expect(Planner.matches(.fileExtension("tf"), in: after).isEmpty)
        #expect(Planner.matches(.type("public.yaml"), in: after).first?.roleAll == "com.apple.dt.xcode")
    }

    @Test func alreadyRevertedIsNotAConflict() {
        let changes = Planner.plan(current: base, desired: [.fileExtension("tf"): "dev.zed.zed"])
        let undo = Undo.plan(reverting: changes, current: base)
        #expect(undo.changes.isEmpty && undo.conflicts.isEmpty)
        #expect(undo.changes.isEmpty)
    }
}

@Suite struct CodecTests {
    @Test func roundTripsThroughPropertyList() throws {
        let entries = base + [HandlerEntry.make(.fileExtension("tf"), roleAll: "dev.zed.zed")]
        let root: [String: Any] = [LSKeys.handlers: entries.map(\.anyValue), "Other": 1]
        let data = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        #expect(try LSHandlersCodec.decode(fileData: data) == entries)
    }

    @Test func malformedEntryThrowsInsteadOfDropping() throws {
        let root: [String: Any] = [LSKeys.handlers: [["LSHandlerContentType": "a"], "oops"]]
        let data = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        #expect(throws: LSHandlersCodecError.entryNotADictionary(index: 1)) {
            try LSHandlersCodec.decode(fileData: data)
        }
    }

    @Test func boolsStayBools() {
        #expect(PlistValue(any: true as NSNumber) == .bool(true))
        #expect(PlistValue(any: 1 as NSNumber) == .int(1))
    }

    @Test func journalCodable() throws {
        let changes = Planner.plan(current: base, desired: [.fileExtension("tf"): "dev.zed.zed"])
        let r = JournalRecord(snapshotID: "x", note: "t", changes: changes)
        let back = try JSONDecoder().decode(JournalRecord.self, from: JSONEncoder().encode(r))
        #expect(back.changes == changes)
    }

    @Test func diffIgnoresOrderButCountsDuplicates() {
        let d = EntryDiff.compare([css, css, scheme], [scheme, css])
        #expect(d.onlyInA == [css] && d.onlyInB.isEmpty)
    }
}
