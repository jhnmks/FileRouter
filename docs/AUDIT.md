# FileRouter: checklist for the audit agent

Use this **alongside your own checklist**. It lists where the risk is, what the author already knows is weak, and the rules you must follow on the owner's Mac.

Read first: `AGENTS.md` (how to build and the safety rules), `docs/MACOS-NOTES.md` (what was learned about macOS, and the safety rules), `docs/DESIGN.md` (what was built).

---

## 0. Rules for the audit

- **Never change the owner's file-type settings** without asking: no `filerouter apply`, `undo`, `restore` or `selftest`, and no Apply or Undo in the window. Read-only commands are fine: `filerouter status`, `list`, `plan`, `groups`, `why <file>`, `snapshots`.
- **Never delete** the LaunchServices preferences domain, `~/Library/Application Support/FileRouter/` or `~/.config/filerouter/config.json`.
- Build and test with Command Line Tools only (no Xcode):
  - `scripts/test.sh`: unit tests
  - `scripts/build.sh`: debug build
  - `scripts/deploy.sh`: bundles `build/FileRouter.app`, installs to `/Applications`, relaunches. Run after app changes.
- Each finding should say: file and line, what goes wrong, how likely it is, and a suggested fix. Separate **bugs** from **style**.

---

## 1. Writing the settings (highest risk)

Files: `Sources/FileRouterPlatform/HandlerStore.swift`, `Committer.swift`, `Engine.swift`, `SnapshotStore.swift`, `Lock.swift`.

- [ ] Reads come from the plist file on disk; writes go through `CFPreferencesSetAppValue` + `CFPreferencesAppSynchronize`. Is that split sound? Can a write lose entries that `lsd` added between the re-read and the write? (There is a known small race window.)
- [ ] An unreadable or malformed preferences file must **throw**, never be treated as empty. Check every path.
- [ ] Only the `LSHandlers` key is written. Nothing else in the domain changes.
- [ ] Entries FileRouter doesn't manage (URL schemes, browser, unknown shapes) are kept **byte for byte**, in place (`PlistValue` round trip, `Planner.applying`).
- [ ] A snapshot is written **and read back equal** before every write (safety rule 1). Binary plist is used so dates and numbers round-trip exactly.
- [ ] `WriteLock` (flock) really stops the CLI and the window from writing or restarting `lsd` at the same time.
- [ ] `lsd` is restarted once per batch, via `Process` with no shell.
- [ ] Helper registration: `LSRegisterURL`, then a 12 s wait before any `lsd` restart. Is the "already registered at this path" check (`HelperStatus.isCurrent`) correct with symlinks and moved apps?

## 2. Planning, undo, "no longer managed"

Files: `Sources/FileRouterCore/Planner.swift`, `Desired.swift`, `Journal.swift`, `Config.swift`.

- [ ] `Undo.plan` reverses only keys that still hold FileRouter's value. Keys changed by others since become conflicts and are left alone.
- [ ] A key that is no longer wanted goes back to its entries in the `initial` snapshot (or is removed if it had none). Is `initial` ever overwritten? (It must not be.)
- [ ] Several extensions can share one type (`.cpp .cc .cxx` = `public.c-plus-plus-source`). A bug here was fixed at v1.0. Since 1.0.1 chosen apps are always written ("lock in"), so the skip check is off in `Engine`; check that lock-in rows are labelled correctly when only some extensions of a type already open in the app.
- [ ] Group, `overrides` and `excluded` ("Not Set" per extension) combine correctly. Overrides win; excluded beats both.
- [ ] Read-only groups (Disk Images & Installers) can never produce a change, even with a hand-edited config.
- [ ] Forbidden types (`html`, browsers, apps, installers, disk images) can't be added as custom extensions or set by overrides.
- [ ] Undo also restores the config file bytes. Check the case where no config existed before.
- [ ] The journal's `managedAfter` is used as "what FileRouter manages now". Check behaviour after several applies and undos in a row.

## 3. The helper (files without an extension)

Files: `Sources/FileRouterHelper/HelperApp.swift`, `Sources/FileRouterCore/Router.swift`, `Sources/FileRouterCore/Sniffer.swift`.

- [ ] It **never** opens a file with "the default app" (that is the helper itself: infinite loop) and never picks itself as the target, including with mixed-case bundle IDs.
- [ ] It never runs a file. Paths are passed as URLs, never through a shell.
- [ ] A missing editor falls back to TextEdit. Nothing installed means show in Finder. A failed open means show in Finder. A file must never be lost silently.
- [ ] Broken config means every file is revealed in Finder, not opened.
- [ ] Lifecycle: several `application(_:open:)` calls before quitting, an 800 ms idle exit, and quitting when launched with no file. Look for races between the batch counter and the exit task.
- [ ] Sniffer: UTF-8 cut at the 8 KB edge, BOMs (UTF-8/16/32), zero bytes, and the **5% control-byte threshold** for legacy encodings. Can binary formats slip through as "text"?
- [ ] Logging: file names are `.private`.

## 4. The window

Files: `Sources/FileRouterApp/*.swift`.

- [ ] `@State` is not used as a macro (its plugin ships only with Xcode); `State(initialValue:)` and a plain `let` model are used instead. Check that state survives view updates.
- [ ] Heavy work (resolving dozens of probe files through a child process, app lists) runs off the main thread. Look for UI hangs or main-actor violations.
- [ ] Status per extension (matches, pending, drift, unmanaged) and the per-category drift banner agree with what `filerouter plan` reports.
- [ ] The refresh retry for files without an extension (up to 4 s, added because the window could open while the helper was being re-registered after an install) is a workaround for an **unconfirmed** timing problem. Is there a better fix?
- [ ] "Ask macOS…" fallback (`NSWorkspace.setDefaultApplication`) is only offered for declared types, never for `public.data`.
- [ ] "Refresh File Icons…" kills only the current user's `iconservicesagent` and Finder, and only after confirmation.
- [ ] Accessibility: VoiceOver labels on icon-only buttons and the coloured tiles.
- [ ] First-launch guide is shown once (`UserDefaults` key `didShowGuide`).

## 5. Packaging

Files: `scripts/bundle.sh`, `scripts/install.sh`, `scripts/deploy.sh`, `Support/*.plist`.

- [ ] The build stays at `build/FileRouter.app`; install copies to `/Applications` and unregisters the build copy, so LaunchServices only knows one helper.
- [ ] Signing is ad hoc, inside out (helper, CLI, app). Not notarized.
- [ ] The CLI lives in `Contents/Helpers/filerouter`, because `MacOS/FileRouter` and `MacOS/filerouter` collide on a case-insensitive disk.
- [ ] Bundle IDs `local.filerouter-app` and `local.filerouter-app.helper` must never change (the helper ID is saved in the user's LaunchServices settings).

---

## 6. Known weak spots (don't spend time rediscovering these)

- Tests: pure logic (`FileRouterCore`) and the platform layer in a temporary-folder sandbox (`FileRouterPlatformTests`). The window has no automated tests.
- The build uses SwiftPM's deprecated native build system (`--build-system native`); the default Swift Build backend fails without Xcode.
- Not built yet:
  - An uninstall that restores every setting before the app is removed (safety rule 9).
  - Snapshot history and "restore to before FileRouter" in the window.
  - Re-registering the helper when the app is moved (open question in `docs/MACOS-NOTES.md`).
- The undocumented LaunchServices preference format may change in any macOS update.
- Finder's icon cache can show the old app's icon until logout; this is a macOS limitation.
- `docs/DESIGN.md` sections 0–13 describe the build history; section 14 summarises the v1.0 state.

---

## 7. Report format

Put findings in `docs/AUDIT-REPORT.md`, grouped as **Critical** (data loss, settings corruption, loops), **High**, **Medium**, **Low / style**. Don't fix Critical or High items without the owner's OK.
