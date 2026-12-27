# FileRouter: project handoff

A small macOS app that sets which app opens which file, including files with **no extension** (`.zshrc`, `LICENSE`, `Makefile`). "FileRouter" is a placeholder name.

**Who this is for:** the developer or coding agent starting the project. Read sections 1 to 4 before writing code. Start with milestone 0.

**How sure we are.** Each finding has a label:

- **[Tested]** seen on the owner's Mac on 25 December 2026
- **[Reported]** from public docs, issues or other projects; not checked by us
- **[Idea]** a suggestion; not checked by anyone

---

## 1. Goal

One window where you choose an editor (Zed first) and apply it to:

1. files with no extension
2. common text and code types
3. extensions that no installed app declares (`.tf`, `.nomad`)

Every change can be previewed and undone.

**Not in version 1:** default browser and mail app, folders, `public.html`, App Store release, cloud sync.

---

## 2. What we learned

### The main problem

- **[Tested]** Most files with no extension have the type `public.data`.
- **[Tested]** `duti -s dev.zed.Zed public.data all` fails with error -50.
- **[Tested]** A helper app that *does* declare `public.data` gets the same -50 through `duti`. Declaring the type is not enough.
- **[Tested]** Writing the entry straight into the LaunchServices preferences and restarting `lsd` works. `duti -d public.data` then returned our helper's ID.
- **[Tested]** Deleting the preferences and restarting put TextEdit back as the default.
- **[Reported]** Zed declares text types but not `public.data`: https://github.com/zed-industries/zed/issues/63958

### Three kinds of file type

| Kind | Example | Normal API | What works |
|---|---|---|---|
| Declared by an app | `.css`, `.yaml` | Works; macOS 26.4+ asks "Use" or "Keep" each time | Normal API, or direct write |
| Declared by no app (`dyn.*`) | `.nomad`, `.zig` | Error -50 | Write an entry keyed by extension |
| `public.data` | `LICENSE` | Error -50 | Write a content-type entry that points to a helper |

- **[Tested]** Our `duti` script reported 29 types set and 165 not set.
- **[Tested]** `dutix` 0.5.3 then reported 86 set, 8 failed, 84 already Zed and 8 kept. The failures were NSCocoaErrorDomain 256 on `public.markdown`, `com.adobe.psjs`, two Kotlin types and `org.gradle.source`. Cause unknown.
- **[Reported]** The normal API can return before the user answers the dialog. Reading the value back at once can give a false "failed".

### Traps

- **One extension can have several types.** `.ts` is TypeScript *and* MPEG video. Setting it moved `.ts` videos from IINA to Zed. **[Tested]**
- **`.gitignore` has no extension.** Setting the extension `gitignore` only matches `foo.gitignore`. The real file needs the `public.data` route.
- **Executables are separate.** A file with no extension and the executable bit is `public.unix-executable`. Leave that type alone, so command-line programs keep opening in the terminal.
- **Unknown extensions can fall back to `public.data`**, so the helper may receive binary files too.
- **`public.html` is tied to the default browser.** Do not touch it.
- **Defaults can be taken over** when another app, often Xcode, is installed or updated. **[Reported]**
- **`lsd` reads handler preferences only when it starts**, so a restart is needed. **[Reported]**
- **`lsd` saves app registrations about 10 seconds after a change.** Restarting it sooner can lose a new registration. Register the helper, wait, then restart. **[Reported]**
- **Restart `lsd` once per batch.** Repeated restarts get slow and cause false failures. **[Reported]**
- **The preference format is not documented by Apple** and may change in any macOS update.

---

## 3. The two existing versions

| | Our first helper | OpenWithPanel |
|---|---|---|
| What it is | AppleScript app made with `osacompile` | Swift app with a built-in helper |
| No-extension files | Yes | Yes |
| Other file types | No | Yes |
| Binary files | Sends them to Zed | Shows them in Finder by default |
| Undo | Manual backup file | Snapshot before each change |
| Takeover alerts | No | Yes |
| Notarized | No | No |
| Needs | No known minimum | macOS 26+ |
| Licence | Ours | MIT |

Everything in the OpenWithPanel column is **[Reported]**: we read search excerpts of its page, and did not run it or read its code.

Project: https://github.com/zhaojiannet/openwithpanel

If you copy any of its code, keep its MIT copyright and licence notice. Read the LICENSE file first.

**What our helper did**

```applescript
on open theFiles
    repeat with f in theFiles
        do shell script "/usr/bin/open -b dev.zed.Zed " & quoted form of POSIX path of f
    end repeat
end open
```

Its `Info.plist` had `CFBundleIdentifier = local.open-in-zed`, `LSUIElement = true` and one document type: `public.data`, role Editor, rank Alternate. It was signed locally with `codesign --force --sign -`.

**The entry that worked [Tested]**

```zsh
D=com.apple.LaunchServices/com.apple.launchservices.secure
defaults export $D ~/Desktop/launchservices-backup.plist
defaults write $D LSHandlers -array-add '{LSHandlerContentType="public.data";LSHandlerRoleAll="local.open-in-zed";LSHandlerPreferredVersions={LSHandlerRoleAll="-";};}'
killall lsd
```

---

## 4. Design

```
Double-click LICENSE
      |
macOS: public.data -> FileRouter Helper
      |
Helper: is it text?
      |-- yes -> open in the chosen editor
      '-- no  -> show in Finder (or the user's other choice)
```

### Two apps in one bundle

- **FileRouter.app**: the window. Reads and changes defaults, keeps snapshots.
- **FileRouter Helper.app**: inside `FileRouter.app/Contents/Helpers/`. No window and no Dock icon. Opens the file, then quits. It is not a daemon.

### Suggested stack

- Swift 6, with SwiftUI for the window and AppKit for the helper
- App Sandbox **off**, because the app must edit another preferences domain
- Minimum macOS: decide after milestone 0. The owner's Mac showed the confirmation dialogs, which points to 26.4 or later.

### Suggested folders

```
FileRouter/
  App/          SwiftUI window
  Helper/       opens files
  Core/         shared logic, no UI
    TextSniffer.swift
    HandlerStore.swift
    SnapshotStore.swift
    LaunchServicesControl.swift
  Tests/
  docs/
```

### Preference entries

By content type, used for `public.data`:

```
LSHandlerContentType       = public.data
LSHandlerRoleAll           = <helper bundle ID>
LSHandlerPreferredVersions = { LSHandlerRoleAll = "-" }
```

By extension, used for `dyn.*` types **[Reported]**:

```
LSHandlerContentTag        = tf
LSHandlerContentTagClass   = public.filename-extension
LSHandlerRoleAll           = dev.zed.Zed
LSHandlerPreferredVersions = { LSHandlerRoleAll = "-" }
```

### Order for applying changes

1. Read the current `LSHandlers`.
2. Save a snapshot to disk and check that it can be read back.
3. Show the user what will change. Continue only when they click Apply.
4. If the helper is new, register it with `lsregister -f` and wait at least 12 seconds.
5. Read `LSHandlers` again, in case another app changed it.
6. Replace matching entries. Keep every other entry exactly as it was.
7. Write through `CFPreferences`, not by editing the plist file. Direct edits can be overwritten by `cfprefsd`.
8. Restart `lsd` once.
9. Check the result for up to 15 seconds before calling it failed.

---

## 5. Starter code

None of this has been compiled or run. Treat it as a starting point.

### Text check

```swift
import Foundation

enum FileKind { case text, binary, unreadable }

func sniff(_ url: URL, limit: Int = 8192) -> FileKind {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return .unreadable }
    defer { try? handle.close() }
    let data: Data
    do { data = try handle.read(upToCount: limit) ?? Data() }
    catch { return .unreadable }

    if data.isEmpty { return .text }
    // UTF-16 files contain zero bytes, so check their marker first.
    if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return .text }
    if data.contains(0) { return .binary }

    // The read limit may cut a UTF-8 character, so allow up to 3 trailing bytes.
    let maxTrim = data.count == limit ? 3 : 0
    for trim in 0...maxTrim where String(data: data.dropLast(trim), encoding: .utf8) != nil {
        return .text
    }
    return .binary
}
```

Known gap: old encodings such as Windows-1253 (Greek) are not valid UTF-8 and will look binary. Consider treating a file as text when it has no zero bytes and very few control characters.

### Helper

```swift
import AppKit

final class HelperDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        let files = Dictionary(grouping: urls, by: { sniff($0) })
        if let other = files[.binary] {
            NSWorkspace.shared.activateFileViewerSelecting(other)
        }
        // Let the editor show its own permission error for unreadable files.
        let toOpen = (files[.text] ?? []) + (files[.unreadable] ?? [])
        guard !toOpen.isEmpty else { return NSApp.terminate(nil) }

        // TODO: read the editor ID from shared settings.
        let ws = NSWorkspace.shared
        guard let editor = ws.urlForApplication(withBundleIdentifier: "dev.zed.Zed")
                ?? ws.urlForApplication(withBundleIdentifier: "com.apple.TextEdit")
        else { return NSApp.terminate(nil) }

        ws.open(toOpen, withApplicationAt: editor,
                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { NSLog("FileRouter: \(error.localizedDescription)") }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
```

Still needed: a `main.swift`, a timeout that quits the helper if it starts with no file, and handling for a second open request that arrives before it quits.

### Helper Info.plist

```xml
<key>LSUIElement</key><true/>
<key>CFBundleDocumentTypes</key>
<array>
  <dict>
    <key>CFBundleTypeName</key><string>Data</string>
    <key>CFBundleTypeRole</key><string>Editor</string>
    <key>LSHandlerRank</key><string>Alternate</string>
    <key>LSItemContentTypes</key>
    <array><string>public.data</string></array>
  </dict>
</array>
```

---

## 6. Safety rules

1. **Never write without a snapshot** that has been read back successfully.
2. **Never delete the whole preferences domain.** That also resets the browser, mail app and everything else.
3. **Never run a file.** The helper only passes it to an editor or shows it in Finder.
4. **Never open a file with "the default app"** from the helper. The default is the helper, so it would loop. Always name the editor.
5. **Never pick the helper as its own editor.**
6. **Pass paths as URLs**, not through a shell command.
7. **Be open about the dialogs.** A direct write skips the macOS "Use / Keep" question, so our own preview and Apply button must replace it. Use the normal API for types that support it, unless the user chooses otherwise.
8. **Do not tell users to turn off Gatekeeper** or other security settings.
9. **Undo before uninstall.** Restore `public.data` before the helper is removed.

---

## 7. Milestones

**0. Prove it on this Mac.** A command-line tool that makes a snapshot, writes one harmless extension entry, restarts `lsd`, checks it and restores it.
*Done when:* before and after exports match.

**1. Helper.** Text goes to Zed, binary files are shown in Finder.
*Done when:* every row in section 8 passes when opened with `open -a`.

**2. No-extension files.** Register the helper and point `public.data` at it.
*Done when:* double-clicking `LICENSE` opens Zed, also after a restart.

**3. Window.** Choose an editor, preview, apply, undo.

**4. Other types.** Groups (config, scripts, web, data), with a warning for `.ts`, `.md`, `.csv` and `.pem`.

**5. Finish.** Takeover check, clean uninstall, icon, signing. Notarization needs a paid Apple Developer account.

For a personal version, stop after milestone 2 or 3.

---

## 8. Test files

| File | Expected |
|---|---|
| `.zshrc`, `LICENSE`, `Makefile` | Editor |
| Empty file, no extension | Editor |
| Greek UTF-8 text, longer than 8 KB | Editor |
| UTF-16 text | Editor |
| Name with spaces, quotes or Greek letters | Editor |
| PNG renamed with no extension | Shown in Finder |
| Executable with no extension | Terminal; the helper is not used |
| File without read permission | Clear error, no crash |
| 10 files opened together | All open once |
| Editor uninstalled | TextEdit |
| File on an external or network drive | Editor |

Also test: undo, undo after a restart, moving the app to another folder, and a macOS update.

---

## 9. More ideas [Idea]

- **Rules by name:** `Dockerfile` in Zed, `LICENSE` in TextEdit.
- **Rules by folder:** files in `~/Developer` open in Zed, everything else in TextEdit.
- **Rules by first line:** `#!/usr/bin/env python3` goes to a chosen editor.
- **Fix `.ts` properly:** send `.ts` to the helper, then TypeScript to Zed and video to IINA. MPEG-TS files have the byte `0x47` every 188 bytes.
- **Hold Option** while opening to choose an app once.
- **Command-line tool:** `filerouter status`, `apply`, `undo`, `doctor`.
- **Profile file** to keep in dotfiles and use on another Mac.
- **"Why did this open here?"** Drop a file to see its type, its default app and which rule matched.
- **Ask Zed to declare `public.data`.** It would add Zed to more "Open With" lists. Our helper test suggests it would not fix the -50 error.

---

## 10. Open questions

- Does the `CFPreferences` API accept the same domain name as the `defaults` command?
- Does the setting survive a macOS update?
- Does macOS 27 behave the same?
- Does moving `FileRouter.app` break the link to the helper?
- Why did the Kotlin and Gradle types fail with error 256?
- What are the final name and bundle ID? Choose before milestone 2, because the ID is saved in the user's settings.

---

## 11. Useful commands

```zsh
# File type
mdls -name kMDItemContentType -name kMDItemContentTypeTree FILE

# Current handlers
defaults read com.apple.LaunchServices/com.apple.launchservices.secure LSHandlers

# Bundle ID of an app
osascript -e 'id of app "Zed"'

# Register an app
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f PATH_TO_APP

# macOS version
sw_vers
```

## 12. Sources

- OpenWithPanel: https://github.com/zhaojiannet/openwithpanel
- Zed issue about `public.data`: https://github.com/zed-industries/zed/issues/63958
- Zed's declared types: https://raw.githubusercontent.com/zed-industries/zed/main/crates/zed/resources/info/DocumentTypes.plist
- Extension entries: https://github.com/jackchuka/macos-apphandlers-bridge/pull/15
- Batching and dialogs: https://github.com/jackchuka/macos-apphandlers-bridge/pull/17
- `lsd` timing: https://github.com/FearlessLang/Reconciliator/pull/10
- macOS 26.4 dialogs: https://scriptingosx.com/2026/03/macos-26-4-brings-more-default-app-confirmation-prompts/
- `dutix`: https://github.com/jackchuka/dutix

---

## First prompt for a coding agent

> Read HANDOFF.md fully. Build milestone 0 only: a Swift command-line tool that snapshots LSHandlers, adds one entry for the extension `filerouter-test`, restarts lsd once, checks the result and restores the snapshot. Follow the safety rules in section 6. Do not touch public.data yet. Show me the plan and ask before running anything that changes my settings.
