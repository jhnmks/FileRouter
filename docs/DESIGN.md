# FileRouter: design

Companion to `docs/MACOS-NOTES.md`, which keeps what we learned and the safety rules from the original project handoff ("the handoff" below). This file says what was built and why.

> **How to read this file.** Sections 0–13 record how FileRouter was designed and built, milestone by milestone, and describe some things that were planned but never built (`doctor`, `FileRouterPlatformTests` as first described, `HandlerFile.swift`, `original-handlers.json`, `UNINSTALL.txt`, and the config keys `noExtensionFiles` and `extensions`). The current state is in **section 14 (v1.0)**, **section 15 (v1.2)** and **section 16 (1.4)**. Where they disagree with earlier sections, the later sections win.

Labels follow the handoff: **[Tested]** on the owner's Mac, **[Reported]** from docs or other projects, **[Idea]** unchecked. **[OWP]** means "read in OpenWithPanel's source code, not run by us" (https://github.com/zhaojiannet/openwithpanel, MIT). We take ideas from it, not code. If code is ever copied, keep its MIT notice.

---

## 0. Decisions

| Topic | Decision |
|---|---|
| App | `FileRouter.app`, bundle ID `local.filerouter-app` |
| Helper | `FileRouter Helper.app`, bundle ID `local.filerouter-app.helper` (saved in LaunchServices; never change it) |
| Minimum macOS | 26.0; documented as "tested on 27" (owner's Mac: 27.2.1) |
| Toolchain | Swift 6.4, SwiftPM only (no Xcode on this Mac). Build with `scripts/build.sh` and test with `scripts/test.sh`: the default Swift Build backend fails with Command Line Tools only, and Swift Testing needs an explicit framework path. A script will assemble and ad-hoc sign the `.app` bundles |
| Sandbox | Off. Hardened runtime on when signing for real |
| Settings (what you want) | `~/.config/filerouter/config.json`, safe to keep in dotfiles |
| State (what happened) | `~/Library/Application Support/FileRouter/` (snapshots, journal, lock). Specific to this Mac, not for dotfiles |
| Undo | Reverses only what FileRouter did. Never overwrites changes made by others since then |
| Build order | CLI first (`filerouter`), then helper, then window. All three share one core library |

Both bundle IDs are already all lowercase. That matters: LaunchServices stores IDs in lowercase, and OpenWithPanel lowercases them before writing **[OWP]**.

---

## 1. Scope

**Version 1:** files with no extension (`public.data`), common text and code types, extensions no app declares (`dyn.*`), preview, apply, undo, takeover check, clean uninstall.

**Not in version 1:** links, browser or mail (`public.html`, `http`, `mailto`), folders, rules by name or folder (planned, see section 9), translations, App Store.

---

## 2. Architecture

### Bundles

```
FileRouter.app/
  Contents/
    MacOS/FileRouter            SwiftUI window
    MacOS/filerouter            CLI (same core)
    Helpers/FileRouter Helper.app/
      Contents/MacOS/FileRouter Helper    AppKit, LSUIElement, no window
```

Nothing runs in the background. The helper starts when macOS hands it a file and quits less than a second after the last one.

### Swift package

```
Package.swift
Sources/
  FileRouterCore/        Pure logic. No AppKit, no disk, no system calls. Fully unit-tested.
    Model/               HandlerKey, HandlerEntry, PlistValue, Change, Plan
    Planner.swift        desired state + current entries -> Plan
    Journal.swift        applied plans and their inverses
    Router.swift         helper decision: file facts + config -> open / reveal
    Sniffer.swift        bytes -> text / binary
    Config.swift         config.json model, versioned
    Catalog.swift        type groups, collision warnings
  FileRouterPlatform/    Thin wrappers around macOS. Each behind a protocol, with fakes for tests.
    HandlerFile.swift    read LSHandlers from disk, write through CFPreferences
    LaunchServices.swift query defaults, LSRegisterURL, NSWorkspace set-default
    LSD.swift            restart lsd, wait
    SnapshotStore.swift  snapshots on disk, read-back check
    Lock.swift           single-writer lock file
  filerouter/            CLI (small hand-written parser; no package dependencies)
  FileRouterHelper/      helper app
  FileRouterApp/         window
Tests/
  FileRouterCoreTests/
  FileRouterPlatformTests/   only read-only or temp-dir tests
Support/
  Info-App.plist
  Info-Helper.plist
scripts/
  bundle.sh              swift build -> assemble .app -> codesign --sign -
```

The Core/Platform split is taken from OpenWithPanel **[OWP]**. The point: everything that decides is pure and testable. Everything that touches the system is small and replaceable.

---

## 3. LaunchServices layer

### Entry formats

By content type (declared types, and `public.data`):

```
LSHandlerContentType       = public.data
LSHandlerRoleAll           = local.filerouter-app.helper
LSHandlerPreferredVersions = { LSHandlerRoleAll = "-" }
```

By extension (`dyn.*` types):

```
LSHandlerContentTag        = tf
LSHandlerContentTagClass   = public.filename-extension
LSHandlerRoleAll           = dev.zed.zed
LSHandlerPreferredVersions = { LSHandlerRoleAll = "-" }
```

The handoff's tested entry includes `LSHandlerPreferredVersions`. OpenWithPanel leaves it out **[OWP]**. We keep it, since it's the tested form. Milestone 0 can try both.

To turn a `dyn.*` type into its extension, use `UTType(id).tags[.filenameExtension]`. When reading, turn `ContentTag` entries back into types with `UTType(filenameExtension:)` **[OWP]**.

### Reading: from the file on disk, not from CFPreferences

Read `~/Library/Preferences/com.apple.LaunchServices/com.apple.launchservices.secure.plist` directly.

Why **[OWP]**: `lsd` writes this file itself, so the `cfprefsd` cache can be out of date. Changing the cached copy and writing it back once wiped out entries that `lsd` had just added.

- File missing: start from an empty list.
- File present but unreadable or malformed: **stop with an error**. Treating it as empty would erase every handler on write.

### Writing: through CFPreferences

```swift
CFPreferencesSetAppValue("LSHandlers" as CFString, entries as CFArray, domain as CFString)
guard CFPreferencesAppSynchronize(domain as CFString) else { throw .synchronizeFailed }
```

This answers handoff open question 1: OpenWithPanel uses exactly this domain name with `CFPreferences` **[OWP]**. Milestone 0 confirms it on this Mac.

Narrowing the race with `lsd`:

1. Read again right before writing.
2. Write.
3. Read again. Every entry we didn't intend to change must still be there, unchanged.

If step 3 fails, stop, report, and don't restart `lsd`.

### Restarting lsd

Run `/usr/bin/killall lsd` through `Process` (not a shell), wait 2 seconds **[OWP]**, then start checking. Once per batch.

### Registering the helper

Use `LSRegisterURL(helperURL, true)` **[OWP]** instead of running `lsregister`. Then wait at least 12 seconds before any `lsd` restart (handoff, `lsd` timing). Only needed when the helper is new or the app moved.

### Two ways to set a type

| Method | Used for | Dialog |
|---|---|---|
| `.direct` (write entry + restart `lsd`) | `public.data`, `dyn.*`, and declared types by default | None. Our preview and Apply replace it |
| `.api` (`NSWorkspace.setDefaultApplication(at:toOpen:)`) | Fallback when a direct write didn't take effect | macOS asks "Use" or "Keep" for each type |

Types where the API always fails (-50) and only `.direct` works: `public.data`, `public.content`, `public.item` **[OWP]**. FileRouter only ever touches `public.data` of these.

**Order:** direct writes, then the `lsd` restart, then API calls. `lsd` writes API changes to the file later, so this order keeps the two from overwriting each other **[OWP]**.

**Fallback:** after the restart, any declared type that didn't take effect is retried through the API, one by one. If the user clicks "Keep", record that type as *declined* and don't ask again **[OWP]**.

Before each API call, check the current value. A previous call may already have changed it **[OWP]**.

### Checking the result

Poll every 0.5 seconds, for up to 15 seconds:

| Key | How to check |
|---|---|
| Declared type | `NSWorkspace.urlForApplication(toOpen: UTType)` |
| `dyn.*` extension | Same, using `UTType(filenameExtension:)` |
| `public.data` | Create a temp probe file with no extension, then `urlForApplication(toOpen: URL)`. This is what a double-click uses |

Compare bundle IDs case-insensitively **[OWP]**. After applying, read back the real system state and show that, not what we intended.

---

## 4. Planning and applying

### Model (in Core)

```swift
enum PlistValue: Sendable, Hashable, Codable { string, int, real, bool, date, data, array, dict }

enum HandlerKey: Hashable, Sendable {
    case contentType(String)                   // compared case-insensitively
    case tag(String, tagClass: String)         // e.g. ("tf", "public.filename-extension")
}

struct HandlerEntry: Sendable, Hashable {
    var raw: [String: PlistValue]              // the whole original dict, never trimmed
    var key: HandlerKey?                       // nil for entries we don't understand (we keep them)
}

struct Change: Sendable {
    let key: HandlerKey
    let before: [HandlerEntry]                 // every entry that matched; [] if none
    let after: HandlerEntry?                   // nil = remove our entry
    let method: Method                         // .direct / .api
    let warnings: [Warning]                    // .sharedExtension, .browserType, ...
}

struct Plan: Sendable { let changes: [Change]; let registerHelper: Bool }

enum Planner {
    static func plan(current: [HandlerEntry], desired: [HandlerKey: String]) -> Plan
    static func applying(_ plan: Plan, to: [HandlerEntry]) -> [HandlerEntry]
}
```

- Entries are kept as raw dictionaries, so "keep every other entry exactly as it was" holds automatically.
- A change replaces **all** entries matching its key, including duplicates and role-specific ones (`LSHandlerRoleViewer` and others). All of them are saved in `before`, so undo can put them back exactly.

### Apply flow

```mermaid
flowchart TD
    A[Take lock] --> B[Read LSHandlers from disk]
    B --> C[Save snapshot, read back, compare]
    C --> D[Plan and show preview with warnings]
    D --> E{Apply?}
    E -- no --> Z[Release lock]
    E -- yes --> F{Helper new or moved?}
    F -- yes --> G[LSRegisterURL, wait 12 s]
    F -- no --> H
    G --> H[Read again, re-plan if changed]
    H --> I[Write direct changes, then check others untouched]
    I --> J[killall lsd once, wait 2 s]
    J --> K[API fallback for anything not applied]
    K --> L[Check each key, up to 15 s]
    L --> M[Append journal record]
    M --> Z
```

The lock is a lock file in the state folder, so the CLI and the window never apply at the same time.

---

## 5. Snapshots, journal, undo

### On disk

```
~/Library/Application Support/FileRouter/
  snapshots/
    initial.plist            first state ever seen; written once, never overwritten
    2026-12-25T14-03-11.plist
    ...                      newest 20 kept, plus initial
  journal.json               one record per apply: id, date, snapshot, changes (before/after), results
  original-handlers.json     what public.data etc. opened with before FileRouter, for "original app"
  lock
  UNINSTALL.txt              how to restore by hand if the app was dragged to the Trash
```

A snapshot is the exact `LSHandlers` array plus metadata (date, macOS build). It counts as saved only after it has been read back and compared equal (safety rule 1).

The "initial" snapshot, the 20-snapshot history and `UNINSTALL.txt` are all ideas from OpenWithPanel **[OWP]**.

### Undo: reverse only our own changes

For each change in the journal record:

- **Current entries for the key still equal our `after`:** put `before` back exactly. That includes *removing* our entry when there was none before.
- **Something else changed the key since:** skip it and report it ("`.yaml` was changed by Xcode, skipped").

Example: Monday you set `.yaml` and `.tf` to Zed. Tuesday an Xcode update takes `.yaml`. Undoing Monday reverts `.tf` and leaves `.yaml` with Xcode.

Two more commands use the same conflict-safe logic:

| Command | What it does |
|---|---|
| Undo (`⌥⌘Z`, `filerouter undo`) | Reverses the last apply. Can be repeated |
| Restore initial | For every key FileRouter ever touched, put back its entries from `initial.plist`, skipping keys others changed |
| Restore snapshot (emergency) | Writes a whole snapshot back. Overwrites everything. Explicit confirmation, lists every difference first |

We can do better than OpenWithPanel here. It restores by *pointing types back to an app*, because it records resolved apps **[OWP]**. We keep raw entries, so undo can remove an entry and give the choice back to macOS, exactly as before.

### Takeover check

On launch of the window, and in `filerouter doctor`: compare the desired state from config with the real state. For every key that differs and isn't *declined*, show who took it and offer "Set back". No background agent.

---

## 6. Helper

### Lifecycle

```swift
@main final class HelperDelegate: NSObject, NSApplicationDelegate
```

- `application(_:open:)` may be called **several times** before the helper quits. Each call is handled and counted.
- After the last batch finishes, wait **800 ms idle** before quitting. If it quit at once, a file opened right after would go to a dying process, fail with -600 and be lost **[OWP]**.
- In `applicationDidFinishLaunching`, if no file has arrived, quit. This happens when someone double-clicks the helper itself **[OWP]**.
- Files are grouped by target app and opened with one `NSWorkspace.open(urls, withApplicationAt:)` per app.
- If opening fails or the app is missing, show the files in Finder instead. A file is never lost silently **[OWP]**.
- If the config is unreadable, show everything in Finder and log why **[OWP]**.
- Logging uses `os.Logger`, subsystem `local.filerouter-app.helper`. File names are logged as `.private` **[OWP]**.

### Router (pure, in Core)

```swift
struct FileFacts { path; contentType; supertypes; kind: .text / .binary / .unreadable }

enum Decision {
    case open(bundleID: String, reason: Reason)
    case reveal(reason: Reason)
}

enum Reason { case binary, editor, original, noRoute, guardTriggered }   // later: .rule(id)
```

Order in version 1:

1. **Binary:** follow `binaryAction`. Options are `reveal` (default), `editor`, or `original` (the app that opened `public.data` before FileRouter, usually TextEdit).
2. **Text or unreadable:** open in `editor`. An unreadable file goes to the editor so it can show its own permission error.
3. **Guards:**
   - A target equal to the helper's own ID becomes `.reveal(.guardTriggered)` (safety rules 4 and 5).
   - A missing editor falls back to TextEdit.

The `Reason` is kept so "Why did this open here?" can show it later.

### Sniffer

First 8 KB:

1. Empty file: text.
2. Byte-order marks for UTF-8, UTF-16 LE/BE and UTF-32 LE/BE: text.
3. Any zero byte: binary.
4. Valid UTF-8, allowing up to 3 cut-off bytes at the 8 KB edge: text.
5. **Legacy fallback:** under 5% control bytes (anything below 0x20 except tab, LF, CR, FF and ESC) counts as text. This covers Windows-1253 and similar.
6. Otherwise: binary.

OpenWithPanel stops at step 4 **[OWP]**. Step 5 is ours and fixes the Greek legacy-encoding gap from the handoff.

---

## 7. Config file

`~/.config/filerouter/config.json`. Written only by FileRouter, or by you. Read by the app, the CLI and the helper.

```json
{
  "version": 1,
  "editor": "dev.zed.Zed",
  "binaryAction": "reveal",
  "noExtensionFiles": true,
  "groups": {
    "config": "dev.zed.Zed",
    "scripts": "dev.zed.Zed"
  },
  "overrides": {
    "public.markdown": "com.apple.TextEdit"
  },
  "extensions": {
    "tf": "dev.zed.Zed",
    "nomad": "dev.zed.Zed"
  }
}
```

- `groups` sets a whole group at once. `overrides` gives a single type its own app; changing the group later leaves overrides alone **[OWP]**.
- `extensions` covers `dyn.*` types (written as extension entries).
- Unknown keys are kept when FileRouter rewrites the file, so newer versions don't lose settings.
- Machine-specific data (declined types, original handlers) is **not** stored here. It lives in the state folder, so the file can be shared between Macs.

---

## 8. CLI

```
filerouter status                  # desired vs actual, per key
filerouter plan                    # what apply would change (read-only)
filerouter apply [--yes]           # preview, confirm, apply
filerouter undo                    # reverse last apply, conflict-safe
filerouter restore initial         # conflict-safe
filerouter restore <snapshot> --force
filerouter snapshot                # save one now
filerouter doctor                  # helper registered? path right? takeovers? file readable?
filerouter why <file>              # type, supertypes, default app, router decision
filerouter selftest                # milestone 0
```

Every command that writes shows the plan and asks, unless `--yes` is given.

---

## 9. Ideas from OpenWithPanel

| Idea | Decision |
|---|---|
| Read the plist from disk, write through CFPreferences, never treat unreadable as empty | **Adopt** (v1, milestone 0) |
| Direct writes first, `lsd` restart, then API; API fallback for declared types | **Adopt** |
| Helper: 800 ms idle exit, quit if launched with no file, reveal on failure | **Adopt** |
| Lowercase or case-insensitive bundle IDs | **Adopt** |
| Core and Platform split with fakes for tests | **Adopt** |
| Initial snapshot, 20 history, `UNINSTALL.txt`, uninstall restores first and stops on any failure | **Adopt** (milestone 5) |
| Groups with per-type overrides | **Adopt** (milestone 4) |
| Exclude `.ts`, `.r`, `.exs`, `.fs` from the Code group (they are video, Rez, Logic, shaders to macOS) | **Adopt** as warnings plus exclusion by default for `.r`, `.exs`, `.fs`. **`.ts` changed in 1.3:** it is in Source Code and routed per file by FileRouter Helper when Source Code has an app (section 16) |
| "What FileRouter wrote" screen listing every place we change | **Adopt** (milestone 3, cheap and builds trust) |
| Diagnose: drop a file to see why it opens where it does | **Adopt** as `filerouter why`, later in the window |
| Rules by name, folder, text or binary, first match wins | **Later.** Router already returns `Reason`, so rules slot in |
| Folder rules via per-file "Open With" | **Later** (fallback if `public.data` writes stop working) |
| Preset export or import (JSON); duti-format export | **Free**, since `config.json` is already portable |
| Links, browser, "Don't Open", 15 languages, update checker | **Skip** in v1 |
| Restoring by pointing back to an app | **Improve:** we restore raw entries (section 5) |

---

## 10. Milestone 0 plan

`filerouter selftest`, run from `.build/`, no app bundle needed.

1. Take the lock.
2. Read `LSHandlers` from disk **and** through `CFPreferencesCopyAppValue`. Report whether they differ (tests the cache finding on this Mac).
3. Save snapshot A, read it back, compare.
4. Show the plan: add `filerouter-test` → `com.apple.textedit` (extension entry). Ask for confirmation.
5. Write, check untouched entries, `killall lsd`, then poll until `.filerouter-test` resolves to TextEdit (up to 15 s).
6. Undo through the journal (the real undo code path, not a full restore), restart `lsd`, then poll until it no longer resolves to TextEdit.
7. Read B. Report the difference between A and B **entry by entry**. Pass when they are equal.
8. Also confirm: no `local.open-in-zed` entry appeared, and `public.data` is untouched.

Read-only commands (`status`, `snapshot`, `why`) can be built and run without asking. `selftest` runs only after the owner approves.

---

## 11. Milestone 0 result [Tested, 26 Dec 2026, macOS 27.2.1]

`filerouter selftest` passed:

- `CFPreferencesSetAppValue` + `CFPreferencesAppSynchronize` on `com.apple.LaunchServices/com.apple.launchservices.secure` works. The file on disk matched exactly what we wrote, right after synchronize. This answers handoff open question 1.
- An extension entry (`LSHandlerContentTag` + `public.filename-extension`, with `LSHandlerPreferredVersions`) took effect 0.1 s after the 2-second post-restart wait, checked from a fresh process.
- Undo through the journal removed it, and the old behaviour came back after 0.1 s.
- Before and after: same 5 entries in the same order, checked by FileRouter and by `defaults read`. The browser (Zen) and Alfred entries were untouched.
- The CFPreferences cache matched the disk both times. The staleness OpenWithPanel reported was not seen here, but we still read from disk.
- Integer `LSHandlerModificationDate` values round-trip unchanged through `PlistValue`.

## 12. Milestone 1 result [Tested, 26 Dec 2026, macOS 27.2.1]

`build/FileRouter Helper.app` (built by `scripts/bundle.sh`) was run with `open -a` on the files from `scripts/make-test-files.sh`. Results are from the helper's own log (`log show --info --predicate 'subsystem == "local.filerouter-app.helper"'`):

| File | Detected | Went to |
|---|---|---|
| `.zshrc`, `LICENSE`, `Makefile`, empty | text | Zed |
| Greek UTF-8 > 8 KB (cut mid-letter) | text | Zed |
| UTF-16 with BOM, Windows-1253 Greek | text | Zed |
| Names with spaces, quotes, Greek letters | text | Zed |
| PNG with no extension | binary | Finder |
| No read permission | unreadable | Zed (shows its own error) |
| 10 files at once | text | one batch, 10 to Zed in one call |
| Two `open` calls back to back | text | 2 batches in one helper process, then quit |

- The helper quit about 0.8 s after the last batch every time. No process was left behind.
- `exec-noext` is `public.unix-executable`, not `public.data`, so the helper will never get it. Confirmed with `filerouter why`.
- Registering the helper (it declares `public.data`, rank Alternate) did **not** change the default: no-extension files still open in TextEdit. Making it the default is milestone 2.
- Not tested live: editor uninstalled (unit test only) and files on network drives.

## 13. Milestones 2 to 4: groups, engine, window [Built, 26 Dec 2026]

**Core**
- `Catalog.swift`: 6 groups (Plain Text, Markdown & Docs, Source Code, Shell Scripts, Config & Data, Files Without Extension).
  - Warnings for shared extensions (`.m`, `.pl`, `.lock`, and `.ts`/`.csv`/`.pem` if added). Since 1.3, `.ts` is in Source Code and routed per file by FileRouter Helper (section 16).
  - Forbidden types: browser files (`html`) and anything that runs or installs (`app`, `command`, `pkg`).
- `Config.swift`: `groups` (group → app), `overrides` (extension → app), `custom` (extra extensions per group), `binaryAction`.
- `Desired.swift`: config → wanted handlers.
  - Overrides win.
  - Files Without Extension → `public.data` → helper.
  - Keys no longer managed go back to their entries in the `initial` snapshot.
  - Keys that already open with the wanted app, and have no entry, are left alone.

**Platform**
- `Engine.swift`: one apply and undo path for both the CLI and the window.
  - Apply: lock, snapshot, register the helper if needed (wait 12 s), commit, journal (records the managed keys and the config bytes before), save config, one `lsd` restart, then check from a fresh process for up to 15 s.
  - Undo: restores the config file too.
- Fallback: if a declared type didn't take effect, the window offers "Ask macOS…" (`NSWorkspace.setDefaultApplication`, with the system's confirmation).

**Window** (`Sources/FileRouterApp`)
- System Settings-style grouped form, with a coloured icon tile per group and the system's own file icons per format.
- App menus show app icons. Each group has "Not Set" (macOS decides); each format has "Same as Group"; both have "Other…".
- Search by extension. Pending-changes bar (Discard / Review and Apply).
- Review sheet shows old app → new app, with warnings. Then a progress view, then a result sheet that shows what macOS actually uses.
- Undo sheet lists what will be put back, and what will be left alone because another app changed it.
- Banner when another app has taken over a type.

**Packaging**
- `scripts/bundle.sh` builds `build/FileRouter.app`, with the helper and CLI in `Contents/Helpers/`, then signs ad hoc.
- `scripts/install.sh` copies the app to `~/Applications` and registers only that copy.
- `scripts/make-icon.swift` draws the app icon.

**Toolchain notes**
- SwiftUI's `@State` macro plugin isn't in Command Line Tools. Use `State(initialValue:)` directly, or a plain `let` for the model.
- The bundled CLI sits in `Contents/Helpers/`, because `MacOS/FileRouter` and `MacOS/filerouter` would clash on a case-insensitive disk.

## 14. State at v1.0 [27 Dec 2026]

Changes since section 13:

- **Window:** sidebar layout (`NavigationSplitView`, always visible). Each category has its own detail pane with a drift banner and Fix button, app badges ("Opens now") and per-extension status (matches, pending, drift, unmanaged). The guide opens from the ⓘ button at the sidebar's top right, from Help (⌘?) and once on first launch.
- **Catalog:** 20 categories (191 extensions) in 5 sections.
  - Text & Code
  - Documents: PDF, Word Processing, Spreadsheets, Presentations, E-books
  - Media: Images, Video, Audio, Camera RAW, Subtitles
  - Design: Fonts, 3D & Design
  - Archives & Installers: Archives, plus Disk Images & Installers, which is **view only** (`isReadOnly`) and never written
- **Config:** `excluded` (per-extension "Not Set": leave it to macOS even when the category has an app).
- **Fix:** the "already effective, skip" check and the check after Apply now cover every extension of a shared type. Before, `.cxx`/`.cc` were skipped because `.cpp` already opened in Zed.
- **Warnings:** kept only where a different *kind* of file is affected (`.key`, `.obj`, and `.pem`/`.r`/`.exs` if added). Shown in the row. (At 1.0 `.ts` was warned about too; since 1.3 it is in Source Code, and when Source Code has an app FileRouter Helper sends each `.ts` file to the Source Code or Video app. The row explains this. See section 16.)
- **Finder icons:** "Refresh File Icons…" restarts the user's `iconservicesagent` and Finder after confirmation. Some icons only update after logout.
- **Install:** `scripts/deploy.sh` (bundle, install to `/Applications`, relaunch). `install.sh` re-registers the embedded helper and waits 2 s.

An audit checklist is in `docs/AUDIT.md`.

**1.0.1**
- **Lock in:** a chosen app is now always written as an entry, even when macOS already picks it. Before, those types had no entry, so a new install could take them over. The review lists these separately as "already open in the app you chose · will be locked in". `Desired.changes` keeps its `isAlreadyEffective` hook, but `Engine` passes `false`.
- **Review sheet:** lists changes to your choices (category app, per-extension app or Not Set, added or removed extensions, the binary-file option) even when no file type changes, with a specific reason for each.
- **Docs:** `HANDOFF.md` was replaced by `docs/MACOS-NOTES.md` (findings, traps, safety rules).

**1.1**
- Files Without Extension: the status row reads "Files without an extension right now", with LICENSE, Makefile and .zshrc as examples.

## 15. State at v1.2 [audit fixes, 28 Dec 2026]

Every finding in `docs/AUDIT-REPORT.md` is fixed (marked ✅ there). The main changes:

- **One transaction per apply.** The undo record is saved as *pending* before anything is written, records the config before and after, and is marked complete only at the end. An apply or undo that stops midway (quit, crash, failed `lsd` restart) is offered at the next launch (**Finish** / **Undo**) or via `filerouter finish`. Quitting and `install.sh` wait while a change runs.
- **Undo** always targets the record the user reviewed, reverses choice-only changes too, keeps later config edits in `~/Library/Application Support/FileRouter/config-backups/`, and is marked done only at the end, so a failed undo can be retried on the same record.
- **What you approve is what runs.** Apply passes the reviewed plan to the engine; if anything changed, nothing is written and the review is shown again. The window reloads the settings file when it becomes active.
- **Ownership** (`ownership.json`): per managed type, the entries from just before FileRouter took it, and what FileRouter last wrote. Releasing ("Not Set", Stop Managing All) puts the earlier entries back only if FileRouter's entry is still there; otherwise the type is left alone. Built from the undo history on first launch.
- **Safety guards.** Forbidden types are checked by what macOS says the type *is* (web pages, links, apps, binary programs, Terminal `.command`/`.tool` files, AppleScript, `.jar`, installers, disk images, configuration profiles); any other script type may be set (owner decision D5), at load time, in Add Extension, and again right before writing. A broken or unreadable settings file blocks planning and is never overwritten; links in a dotfiles folder stay links.
- **Status per macOS type** (`Status.swift` in Core) is shared by the window, the review and the plan. Extensions with one macOS type (`.md`/`.markdown`) are linked and change together (D2). A missing app freezes its types instead of writing it again.
- **Ask macOS…** runs through the engine with a lock, a snapshot and an undo record, only for declared types.
- **Tests:** a temporary-folder sandbox with stubbed system hooks (`Tests/FileRouterPlatformTests`); writes never reach the real settings from a test.
- **Owner decisions:** D1 just before, D2 linked rows, D3 `selftest` removed, D4 no default editor (macOS's text editor is used), D5 any script type may be set; runnable files stay blocked.

## 16. Review 2 fixes (1.4) [released 29 Dec 2026]

Fixes for `docs/audit-review-2.md` (review of 28 Dec 2026). The app's `Info.plist` files still say 1.3.0 until the release.

**Uninstall** (the window, `filerouter prepare-uninstall` and Homebrew all use the same engine path)
- **No more "apply an empty configuration".** Uninstall puts types back straight from the ownership list (`ownership.json`) under one write lock: a snapshot, an undo record with the note "uninstall", one write, one `lsd` restart. The settings file is never read or rewritten, so a settings file with a mistake can't block uninstalling, and choices can't be lost.
- **Success is decided by the settings on disk:** nothing may still name FileRouter Helper. "Which app opens it now" after putting a type back is only a note, because macOS may pick another app (the original was deleted, or macOS's default is the same app). The same holds for undo and for Not Set in a normal apply. Apps the user just chose must still really open; that check is unchanged and can offer **Ask macOS**.
- **Helper entries are always FileRouter's.** If FileRouter lost track of one (after `filerouter restore <id>` or a deleted state folder), uninstall lists it ("goes back to macOS's choice") and removes it.
- **Unfinished changes come first.** An unfinished apply or undo blocks a new apply, Ask macOS, Undo Back to Here (unless that record is in the list) and uninstall; the window shows the "didn't finish" sheet with **Finish** and **Undo**. `prepare-uninstall` finishes it first (asks unless `--yes`).
- **Nothing counts as applied afterwards.** `applied-config.json` is removed, so after reinstalling, Review and Apply then Undo keeps the choices. FileRouter 1.3 left the emptied choices as "last applied" after its uninstall; 1.4 ignores that leftover.
- **Cleared choices.** FileRouter 1.3 could empty the settings file when its uninstall stopped. If the newest history change put every type back and left no choices (which is also what Stop Managing All looks like), the window shows "Your choices were cleared on …" with **Restore Choices** (writes the old choices back into the settings file after saving a copy; no file type changes) or **Keep Cleared**. `filerouter status` mentions it too.
- **Unregistering.** macOS is told to forget every registered FileRouter Helper (this copy's and the one macOS currently knows). If `lsregister` can't start, FileRouter reports it instead of crashing.
- **"Also delete my data":** the settings file first (if it's a link into a dotfiles folder, only the link is removed and the dotfiles file stays; the user is told where), history last; the lock file is removed after the lock is released. Start Over does the same for links and works when run twice.
- **The "Uninstalled" sheet** blocks everything except Quit, and FileRouter quits when it closes. If moving itself to the Trash failed, the title says "Almost Done: Move FileRouter to the Trash". If installed with Homebrew, it says to also run `brew uninstall --cask filerouter`. Return no longer starts Uninstall.
- **`prepare-uninstall` exit status:** 0 = safe to delete FileRouter; 1 = don't (a type still opens with FileRouter Helper, an `lsd` restart is still owed, that couldn't be checked, or the user said no). Any other failure prints a warning and exits 0 when nothing uses the helper (D1). It waits up to 30 s if another FileRouter holds the lock, lists types left alone even when nothing else changes, and always asks unless `--yes`.
- **Homebrew cask** (`packaging/homebrew/Casks/filerouter.rb`): `must_succeed: true`, so exit 1 stops `brew uninstall`/`brew upgrade` before the app is deleted. If the app isn't in the cask's folder, it says so and leaves types alone. `--zap` also deletes `~/Library/Preferences/local.filerouter-app.plist`. It needs FileRouter 1.4 or later: 1.3's app has no such exit codes, so the cask was published together with 1.4.
- **Quit requests.** When another app asks FileRouter to quit (Homebrew's `uninstall quit:`), it quits without the "discard unapplied changes?" question. Logout and shutdown still ask.
- **`brew upgrade`** still puts types back first, because Homebrew can't tell an upgrade from an uninstall (D2). Afterwards the window shows "FileRouter was updated or reinstalled… Apply them to set your file types again" with **Review and Apply**, and statuses read "not applied yet" instead of "taken over". Statuses now compare with what FileRouter really applied (its ownership list), not with the settings file.

**Undo**
- **Undo and Undo Back to Here are one combined change:** one snapshot, one write, one restart, one check, one row per type. The records are undone in memory, newest to oldest, so the conflict rules are the same as undoing them one at a time. If it stops, `finish` completes all of them together.
- **"Restart needed" is saved before writing**, for undo and uninstall as for apply, so a retry after a failed `lsd` restart still restarts.
- **Conflicts.** A type another app changed is no longer FileRouter's if FileRouter didn't manage it before that change, so no empty review is left behind.
- **Restores.** Undoing a snapshot restore keeps the ownership list; finishing an interrupted restore keeps the last applied choices.
- **Helper first.** An undo that puts back a FileRouter Helper entry first makes sure macOS knows the helper in this copy (registers it if needed).
- **CLI:** `filerouter undo` now reports a write that didn't read back exactly.

**The helper and moving the app**
- **One question, one answer.** A single function answers "which types use the helper?" (files without an extension and `.ts`). The moved-app repair, the recheck after a restart, the notices and uninstall all use it.
- **Another copy of FileRouter** (D5). If macOS knows the helper in another copy that still exists (and isn't temporary or in the Trash), FileRouter no longer takes it over just by being opened. A bar says where the other copy is, with **Use This Copy** and **Keep the Other**; it never suggests deleting the other copy. Temporary places are refused: `/tmp`, `/var/tmp`, `/var/folders` (with or without `/private`), the Trash (`~/.Trash`, `/Volumes/*/.Trashes`), App Translocation and read-only disk images. After registering, FileRouter checks that macOS really uses this copy.
- **Registering fails.** An apply still sets everything else; only the helper's types (files without an extension, `.ts`) stay as they were, and the result says why.

**`.ts` files** (FileRouter Helper; only when Source Code has an app and `.ts` follows its category)
- **Video is recognised even when a recording starts mid-packet:** the sync byte `0x47` may sit at any of the first 188 (or 192) positions. Text that is mostly printable ASCII never counts as video.
- **Video goes to** the Video app → the app that opened `.ts` before FileRouter → macOS's default app for movies → shown in Finder. Never a text editor.
- **Neither text nor video, or unreadable:** follows "Files that aren't text" (D4).
- **Source Code app not installed:** `.ts` is left alone like the other code types and marked "isn't installed".
- **The 3-second read limit really works** (`Deadline`): slow network disks or iCloud files no longer hold the helper.

**Finder service** ("Always Open This Kind With…")
- Opens FileRouter's window with a sheet. It refuses, with a message, while FileRouter is busy, another sheet is open, a change didn't finish, or the settings file has a problem (the window then shows its repair options). If the service just started FileRouter, it waits for the settings to be read.
- **For `.ts` it asks** (D3): "TypeScript files" (sets the Source Code app, for all Source Code files, which it says), "Video files" (sets the Video app; needs a Source Code app so each file is checked) or "Every .ts file, video included" (one app, no per-file check). The default follows what the clicked file is.
- **The review shows only this change**, planned from the saved choices. Cancel drops it. Other unapplied edits in the window are kept separately and stay unapplied afterwards. With several files selected it says only the first kind is set. **Other…** lets you pick any app.

**Small texts**
- Errors always read in plain words (one error protocol).
- "Files without an extension" everywhere.
- Results show the app files really open in, not "FileRouter Helper".
- History shows loading and failed states, uses clearer titles ("Apply · 3 file types and your choices", "Uninstall: every type put back"), and explains that `restore initial` is different from restoring a snapshot.
- README, the in-app guide, `docs/ROADMAP.md` and `docs/MACOS-NOTES.md` now match the app (review 2, L10 and L20).

**Owner decisions (review 2)** — numbered separately from section 15's. Listed so the owner can object:
- **D1** A failed release stops `brew uninstall`/`brew upgrade` only if something still points at the helper.
- **D2** `brew upgrade` keeps putting types back, with one-click re-apply.
- **D3** The `.ts` Finder choice asks which files are meant.
- **D4** `.ts` content that is neither text nor video follows "Files that aren't text".
- **D5** A second copy only takes over the helper if the registered one is gone or the user agrees.

## 17. Open questions (remaining)

- Does `LSHandlerPreferredVersions` matter? Tested form has it, OpenWithPanel omits it.
- Does the setting survive a macOS update? (Test on the next 27.x update.)
- Does moving `FileRouter.app` break the helper link? Plan: on each launch, `doctor` checks the registered helper path and re-registers if it's wrong.
- Why did the Kotlin and Gradle types fail with error 256 under `dutix`? Re-test with the direct method in milestone 4.

