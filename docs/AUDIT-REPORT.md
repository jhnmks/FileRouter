# FileRouter audit report

Audited 28 December 2026, version 1.1.0 (commit `8825fc9`), against [`AUDIT.md`](AUDIT.md). This is a list of findings only: no app code was changed, and no file-type settings on the owner's Mac were changed.

Totals: 8 Critical, 9 High, 23 Medium, and a Low / style list.

## Read this before fixing anything

**The owner must approve Critical and High fixes first** (`AUDIT.md` §7).

1. **Don't write tests that call `Engine.apply`, `Engine.undo`, `Committer.commit` or `HandlerStore.write` until C8 is fixed.** `Paths` can be pointed at a temporary folder, but writes still go to the real LaunchServices settings of whoever runs the test.
2. Don't run `filerouter apply`, `undo`, `restore` or `selftest`, or press Apply or Undo in the window, without asking the owner. `snapshot` is not read-only either: it writes a snapshot and can delete the oldest one.
3. Never delete the LaunchServices preferences domain, `~/Library/Application Support/FileRouter/` or `~/.config/filerouter/config.json`.
4. Use Command Line Tools only. After changing the app, run `scripts/test.sh`, then `scripts/deploy.sh`. Keep the build at `build/FileRouter.app`.
5. Line numbers match commit `8825fc9`. They will move as you edit, so search for the function name if a line doesn't match.

### Evidence labels

| Label | Meaning |
|---|---|
| **Reproduced** | Happened when run in a separate copy of the code. That copy wrote to a temporary plist, with the `lsd` restart and helper registration replaced by stubs. |
| **Code** | The cited lines were read and show the problem. It was not run. |
| **Reviewer** | Reported by an egm plugin reviewer and not checked line by line. Confirm it before fixing. |
| **Needs a Mac test** | Depends on macOS or SwiftUI behaviour that was not tested. |

Path prefixes: **Core** = `Sources/FileRouterCore/`, **Plat** = `Sources/FileRouterPlatform/`, **App** = `Sources/FileRouterApp/`, **Helper** = `Sources/FileRouterHelper/`, **CLI** = `Sources/filerouter/`.

## Suggested fix order

1. **C8**: make writes safe to test. Then add tests that use a temporary folder.
2. **C7**: block forbidden types.
3. **C4, C5, M3**: load and save the config safely.
4. **C1, C2, C3, H2, H3, H4, H5**: redesign the apply/undo record once. These share a cause, so patching them one at a time will conflict.
5. **C6, H1, M2, M4**: make "Not Set" and `restore` respect other apps' changes.
6. **H6, H7, M7–M12**: work out status per macOS type, in Core, with tests.
7. **H8, H9, M13, M14**: busy state, ordered refreshes, less work on the main thread.
8. The rest: command line, scripts, wording, accessibility, docs, dead code.

## Decisions for the owner

| # | Question | Recommendation |
|---|---|---|
| ✅ D1 | When a type becomes "Not Set", should it return to the first state FileRouter ever saw, or to the state just before FileRouter took that type over? (H1) | Just before FileRouter took it over. |
| ✅ D2 | How should the window show extensions that macOS treats as one type, such as `.md` and `.markdown`? (H6) | Keep one row each, link them, and change them together. |
| ✅ D3 | Should `selftest` stay in the released command-line tool? (L4) | Remove it. Its milestone is finished. |
| ✅ D4 | Should the default editor stay Zed for everyone? (L4) | Use TextEdit unless the user chooses. |
| ✅ D5 | Which script types may be set? `.sh`, `.zsh` and `.py` are in Source Code today. (C7) | Keep them on an explicit allowlist. |

**Owner's answers (29 Dec 2026):** D1 just before FileRouter took it over. D2 one row each, linked, changed together. D3 removed. D4 no default editor: macOS's own text editor is used unless you choose one. D5 loosened: any script type may be added; files that run something directly (`.command`, `.tool`, AppleScript, `.jar`, binary programs) stay blocked.

**Status:** every finding below is fixed (✅). Done on 29 Dec 2026 in this order: phase 1 (C8), 2 (C7, C4, C5, M1, M3), 3 (C1, C2, C3, H2–H5, M4–M6), 4 (C6, H1, M2), 5 (H6, H7, M7–M12), 6 (H8, H9, M13–M17), 7 (M18–M23), 8 (L1–L6). 99 tests pass. No file-type settings on the owner's Mac were changed.

---

# Critical

## ✅ C1. An apply that fails or is interrupted can't be undone or finished

- **Where:** Plat/`Engine.swift:144-162`, App/`FileRouterApp.swift:5-7`, `scripts/install.sh:14`
- **Type:** bug. **Evidence:** Reproduced.
- **What goes wrong:** The order is: write settings, add the undo record, save the config, restart `lsd`, check. A failure after the write leaves the new settings on disk:
  - **The record can't be saved:** the settings are changed, and there is no undo record.
  - **The config can't be saved:** the settings are changed, and `lsd` is not restarted.
  - **The `lsd` restart fails:** trying again finds nothing to change, so `lsd` is never restarted. The window then says "Settings Saved. No file types needed to change."
  - **The app quits midway:** the result is the same. Nothing blocks ⌘Q during an apply, and `install.sh` kills the window without checking whether it is busy.
- **Likelihood:** low per apply, but recovery is by hand.
- **Fix:**
  1. Save a *pending* undo record before writing, and mark it complete at the end.
  2. After any write, always attempt the `lsd` restart, even if a later step fails.
  3. Save a "restart needed" marker, and clear it only after a successful restart.
  4. At launch, detect a pending record and offer to finish or undo it.
  5. Return `.terminateLater` or `.terminateCancel` from `applicationShouldTerminate` while busy, and make `install.sh` respect the write lock.
- **Test:** make each step fail in turn. Every time, undo must still work and a retry must restart `lsd`.

## ✅ C2. A failed undo is marked as done, so the next Undo reverses an older apply

- **Where:** Plat/`Engine.swift:224-233`, Plat/`ConfigStore.swift:35-41`, App/`AppModel.swift:642-660`
- **Type:** bug. **Evidence:** Reproduced.
- **What goes wrong:** The record is marked undone before the config is restored and `lsd` is restarted. With the config folder missing, the first Undo reverted the PDF setting and then failed. Clicking Undo again reverted the *previous* apply too. `restore` doesn't recreate the folder, and the window doesn't reload its config after a failed undo.
- **Likelihood:** low. It needs a failure midway, but clicking Undo again is the natural response.
- **Fix:** mark the record undone last. Create the folder in `restore`. Let a retry finish the same record, including the restart, even if no entries are left to change. Reload the config after failure as well as success.
- **Test:** a failed undo followed by a second undo must act on the same record.

## ✅ C3. Changes to choices alone get no undo record, so Undo reverses the wrong apply

- **Where:** Plat/`Engine.swift:149`, App/`Sheets.swift:127`
- **Type:** bug. **Evidence:** Reproduced.
- **What goes wrong:** A record is written only when a file type or the managed set changes. These changes are saved with no record:
  - the editor for files without an extension
  - what to do with files that aren't text (`binaryAction`)
  - some "Not Set" choices

  The review sheet still promises "You can undo this from the toolbar at any time." After changing only the editor, one Undo reversed the *first* apply and deleted the config file.
- **Likelihood:** high. This is ordinary use.
- **Fix:** add a record whenever the config bytes change. List the choices that will be restored in the undo sheet.
- **Test:** apply types, apply only a new editor, then undo. Only the editor should go back.

## ✅ C4. A config file with a mistake in it is treated as empty and then overwritten

- **Where:** App/`AppModel.swift:499-508`, Plat/`ConfigStore.swift:20-32`
- **Type:** bug. **Evidence:** Reproduced.
- **What goes wrong:** If the file doesn't parse, the window shows an alert and continues with empty defaults. The plan then releases every type FileRouter manages, and Apply replaces the broken file with defaults. One unknown value, such as a misspelled `binaryAction`, is enough. Undo gets the text back only if that apply wrote a record.
- **Likelihood:** medium. The README suggests keeping the file with dotfiles, where hand edits and merge conflicts are normal.
- **Fix:** give the model three states: missing, valid and unreadable. When it is unreadable, block plan and apply, and offer **Show File**, **Try Again** and **Start Over** (which makes a backup first). `ConfigStore.save` must refuse to replace a file it can't parse.
- **Test:** invalid JSON and unknown values must produce no plan and leave the file unchanged.

## ✅ C5. A config file that can't be read is treated as missing, and Undo can delete it

- **Where:** Plat/`ConfigStore.swift:10-17`, Plat/`Engine.swift:148,229`
- **Type:** bug. **Evidence:** Reproduced with permissions removed.
- **What goes wrong:** `rawData()` uses `try?`, so any read error looks like "no file". `load()` returns defaults without an error, the command line and the window plan to release everything with no warning, and the undo record says there was no config. Undo then deleted the real file. The helper also opens files in the default editor instead of showing them in Finder, which breaks `AUDIT.md` §3.
- **Likelihood:** low. Causes include wrong permissions, a link to an unmounted disk, or a cloud file that isn't downloaded.
- **Fix:** return nil only when the file really doesn't exist. Throw for every other error, and treat a link with no target as an error.
- **Test:** no permission, a broken link, and a folder at that path must all throw.

## ✅ C6. Setting a type to "Not Set" can overwrite another app's change

- **Where:** Core/`Desired.swift:56-58`
- **Type:** bug. **Evidence:** Reproduced.
- **What goes wrong:** When FileRouter stops managing a type, it puts back the original entry without checking who owns the current one. If another app or Finder's "Change All…" changed the type since, that change is lost. This affects "Not Set", Reset All and removing an extension. It contradicts `README.md:17`: "never overwrites changes made by other apps."
- **Likelihood:** medium.
- **Fix:** release a type only if its current entry matches what FileRouter last wrote. Otherwise leave it, stop managing it, and say so in the review and the result.
- **Test:** apply, change the entry from outside, set Not Set, apply. The outside change must survive.

## ✅ C7. Web pages, installers and other forbidden types can be set

- **Where:** Core/`Catalog.swift:142-153,166-177`, Plat/`TypeResolver.swift:26-30`, Core/`Desired.swift:38-40`
- **Type:** bug that breaks a safety rule. **Evidence:** Reproduced (planned changes only).
- **What goes wrong:** The block is a list of lowercase extensions, but macOS sets *types*, and many extensions can lead to one type:
  - **Add Extension** accepts `shtm`, and the plan becomes `public.html → Zed`. It also accepts `xht`, `xhtm`, `inetloc`, `fileloc`, `scptd`, `saver`, `jar`, `mobileconfig`, `sparsebundle`, `cdr` and `dylib`.
  - A hand-edited config with uppercase keys gets past every check: `HTML` gives `public.html`, `PKG` gives the installer type and `COMMAND` gives the Terminal script type. This also gets around the read-only Disk Images & Installers group.
  - An override with an empty name (`""`) points `public.data` straight at an app and skips the helper.
- **Likelihood:** low by accident, medium for people who edit the config.
- **Fix:**
  1. Lowercase and validate every extension when the config is loaded.
  2. Check the *resolved type* as well as the extension. Block web pages, applications, executables, installers, disk images, internet locations and configuration profiles.
  3. List `public.xhtml` by name. It does not conform to `public.html`.
  4. Keep an explicit allowlist for scripts (D5).
  5. Allow only the "files without an extension" category to produce `public.data`.
  6. Repeat the check just before writing, as a last guard.
- **Test:** every example above must give no change, through the sheet and through a hand-edited config.

## ✅ C8. A test using a temporary folder would overwrite the real macOS settings

- **Where:** Plat/`HandlerStore.swift:36-51`
- **Type:** bug that nothing triggers today. **Evidence:** Code.
- **What goes wrong:** `readFromDisk` uses the folder it is given, but `write` and `readFromCache` always use the real preferences domain. `LaunchServicesControl.restartLSD` is also global. A test with a temporary home would read an empty list and write it over the real settings.
- **Likelihood:** none today. High once someone adds the missing platform tests.
- **Fix:** put reading, writing, restarting `lsd` and registering the helper behind small interfaces that tests can replace. At minimum, make `write` and the restart throw unless `paths` is the real home folder.
- **Test:** writing with a temporary `Paths` must throw or stay inside that folder.

---

# High

## ✅ H1. "Not Set" goes back to the oldest known state, not the latest one

- **Where:** Core/`Desired.swift:57`, Plat/`Engine.swift:115`, Plat/`SnapshotStore.swift:41-43`
- **Type:** design problem; owner decision D1. **Evidence:** Reproduced.
- **What goes wrong:** Released types return to the `initial` snapshot, taken the first time FileRouter wrote anything. If the user later chose an app in Finder and *then* gave the type to FileRouter, releasing it restores the older app. In the test, the user's own choice was replaced by an app from long before.
- **Likelihood:** medium, and it grows with time.
- **Fix:** for each managed type, store the entry from just before FileRouter took it, plus the last value FileRouter wrote. C6 needs the second value. Fill this in for existing users from the `before` values in the undo records.

## ✅ H2. Undo from the command line doesn't restore the config

- **Where:** Plat/`Engine.swift:148`, CLI/`ApplyCommands.swift:45-51`
- **Type:** bug. **Evidence:** Reproduced.
- **What goes wrong:** On the command line you edit the config and then run `apply`. The "before" copy is read during the apply, so it is already the edited version. After edit, apply and undo, the config still asked for the change and the next plan listed it again.
- **Likelihood:** high for command-line users.
- **Fix:** keep a copy of the last *applied* config in the state folder and use it as the "before" version.

## ✅ H3. Undo discards config edits made after the apply

- **Where:** Plat/`Engine.swift:229`, Plat/`ConfigStore.swift:35-41`
- **Type:** bug (data loss). **Evidence:** Reproduced.
- **What goes wrong:** Undo replaces the whole config file with the old copy. A category added by hand after the apply was lost.
- **Likelihood:** low to medium.
- **Fix:** store the config as it was right after the apply. If the file differs at undo time, ask, or save a backup and say where it is.

## ✅ H4. A write that doesn't land correctly is ignored

- **Where:** Plat/`Engine.swift:146,226`, Plat/`Committer.swift:21-28`, App/`Sheets.swift:373-379`
- **Type:** bug. **Evidence:** Code.
- **What goes wrong:** After writing, the code reads the file back and compares. `DESIGN.md` §3 says to stop on a mismatch and not restart `lsd`. Instead:
  - Apply continues, and the window never shows the mismatch.
  - Undo discards the result and never checks which app opens the files, yet says "Everything FileRouter changed is back to how it was."
- **Likelihood:** low.
- **Fix:** treat a mismatch as a failure with its own recovery steps. Check the result of an undo in the same way as an apply. The small race between the last read and the write (`AUDIT.md` §1) can't be fully closed, so say that in the docs.

## ✅ H5. What you approve may not be what runs

- **Where:** Plat/`Engine.swift:127-136,215-223`, App/`AppModel.swift:499-550`, App/`MainView.swift:361-367`
- **Type:** bug. **Evidence:** Code.
- **What goes wrong:** Apply makes a new plan after you confirm, and Undo picks the newest record at that moment. Either can differ from what the sheet showed, for example if the command line ran in between. The window also reads the config only at launch and after a successful undo. Refresh says "Read the current settings again" but doesn't reload the file, so the next Apply overwrites outside edits.
- **Likelihood:** medium when using both the window and dotfiles or the command line.
- **Fix:** pass the approved changes, or the undo record's ID, together with a fingerprint of the config. If anything differs, show the review again. Reload the config on Refresh and when the window becomes active, and ask if there are unapplied edits.

## ✅ H6. Extensions that share a macOS type affect each other without warning

- **Where:** Core/`Desired.swift:21-41`, App/`AppModel.swift:125-138,323-343`, App/`MainView.swift:279-311`
- **Type:** bug and missing explanation; owner decision D2. **Evidence:** Reproduced (planning), Code (window).
- **What goes wrong:** macOS stores one app per type, but the window treats each extension separately. On this Mac the shared sets include `md`/`markdown`, `jpg`/`jpeg`, `js`/`mjs`, `yaml`/`yml`, `txt`/`text`, `tiff`/`tif`, `mpg`/`mpeg`, `aiff`/`aif`, `ogg`/`opus`, `hpp`/`hh` and `cpp`/`cc`/`cxx`.
  - Giving `.md` its own app also moves `.markdown`.
  - Setting `.md` to "Not Set" does nothing while `.markdown` still follows the category.
  - If two of them have different apps, the last one alphabetically wins, with no message.
  - Adding `.jpe` to Source Code sends all JPEG images to the code editor.
  - The window can show a permanent warning whose **Fix…** button changes nothing.
- **Likelihood:** high. Markdown, JPEG and YAML are common.
- **Fix:** work out status per type, in Core, from the same function the plan uses. Show "Shares its type with .markdown". Change linked extensions together, reject conflicting choices, and warn in Add Extension when a new extension shares a type with another category.

## ✅ H7. A new editor for files without an extension looks already applied

- **Where:** App/`AppModel.swift:331-341`, App/`MainView.swift:503-509`, App/`Sheets.swift:65-67`
- **Type:** bug. **Evidence:** Code.
- **What goes wrong:** The status only checks that the helper owns the type. After choosing TextEdit instead of Zed, the window shows a green "Opens in TextEdit" before anything is applied. The review then says "no file opens in a different app", which is wrong.
- **Likelihood:** high. It happens every time this editor is changed.
- **Fix:** compare the chosen editor with the saved one, show it as pending, and list it in the review as a real change.

## ✅ H8. Menu commands still work during an apply or undo

- **Where:** App/`FileRouterApp.swift:24-49`, App/`AppModel.swift:116,465-469,585-588,629-640`
- **Type:** bug. **Evidence:** Code. **Needs a Mac test:** SwiftUI may disable some of these while a sheet is open.
- **What goes wrong:** Review and Apply (⌘Return), Undo (⌥⌘Z), Guide (⌘?), Discard and Refresh don't check whether work is running. They can replace the progress sheet, hide the result, or reset the choices midway.
- **Likelihood:** medium.
- **Fix:** add one `isBusy` value to the model. Disable these commands with it, and check it inside each function too.

## ✅ H9. "Ask macOS…" skips every safety step

- **Where:** App/`AppModel.swift:611-627`, App/`Sheets.swift:221,254-268`
- **Type:** bug. **Evidence:** Code.
- **What goes wrong:** It changes settings with no lock, no snapshot and no undo record. It also:
  - is offered for extensions no app declares, then silently skips them
  - asks once per extension instead of once per type
  - shows no progress
  - closes whatever sheet is open when it finishes
  - keeps only the last error message
- **Likelihood:** medium when the button appears. The button itself is rare.
- **Fix:** move it into `Engine` with the same lock, snapshot and record as an apply. Offer it only for declared types, ask once per type, and show one result list.

---

# Medium

## Safety and stored data

✅ **M1. A LaunchServices file that can't be reached counts as empty.** Plat/`HandlerStore.swift:25-33`. *Reproduced.* `fileExists` returns false when the parent folder can't be opened. The next write would then drop every other app's entry. Very unlikely, severe effect. **Fix:** treat only "no such file" as empty, and refuse to write if the file looks empty but `readFromCache` returns entries.

✅ **M2. A damaged or missing `initial` snapshot is ignored.** Plat/`Engine.swift:115`, Plat/`SnapshotStore.swift:41-43,91-94`. *Reproduced.* `try? … ?? current` makes "Not Set" do nothing while the type stops being managed. A bad `initial` file also stays in place if its read-back check fails. **Fix:** if there are types to release, show an error; delete a new `initial` that fails its check.

✅ **M3. Saving breaks a linked config file.** Plat/`ConfigStore.swift:31,37`. *Reproduced.* An atomic write replaces the link with a normal file, so the copy in the dotfiles folder stops updating. `README.md:39` recommends dotfiles. **Fix:** resolve the link and write to its target.

✅ **M4. `filerouter restore` can lose changes made while it waits.** CLI/`WriteCommands.swift:7-32`. *Code.* It reads the current state, waits for your answer, then snapshots the *old* reading and writes. It holds the lock while waiting, adds no undo record, reports success when the read-back differs, and `restore initial` overwrites everything although `DESIGN.md` calls it conflict-safe. **Fix:** ask first, then lock, read again, snapshot and write; add a record; exit with an error on a mismatch.

✅ **M5. The undo history grows forever, and one bad record blocks everything.** Plat/`JournalStore.swift:9-26`. *Reproduced.* The whole file is rewritten on each apply. After 25 applies, 5 records pointed to deleted snapshots. One record that doesn't decode stops plan, apply and undo with a raw error. **Fix:** keep a limited history, decode records one at a time, and show a clear message with a way to recover.

✅ **M6. Snapshots are used up by applies that change nothing.** Plat/`Engine.swift:135`. *Code.* The snapshot is taken before planning, so useful older ones are pushed out of the 20 kept. It is also taken before the 12-second helper wait. **Fix:** plan first, register the helper, then read, snapshot and write. Move `restore` and `selftest` writes behind `Engine`, then make `HandlerStore.write` internal, so nothing can write without a snapshot.

## Status and review

✅ **M7. A new extension in an applied category looks taken over.** App/`AppModel.swift:335-343,449-454`. *Code.* It should show as waiting to be applied. **Fix:** compare it with the extensions that were actually applied.

✅ **M8. "Not Set" shows no waiting mark.** App/`AppModel.swift:339,355-369`. *Code.* A type about to be released looks the same as one never set. **Fix:** add a "will be released" status.

✅ **M9. False warnings appear just after an apply or undo.** App/`AppModel.swift:601-606,653-658`. *Code.* The saved choices update before the new status arrives. After a failed apply, the saved choices may also not match the disk, so Discard can plan to reverse things. **Fix:** update both together, and reload the config after a failure.

✅ **M10. An app that was uninstalled causes a permanent warning.** App/`AppModel.swift:249-256`, App/`MainView.swift:303-308`. *Code / Reviewer.* Fix… writes the same missing app again. The plan never checks that the app exists or that category names are valid. **Fix:** show "App not installed", ask for another app, and report unknown categories.

✅ **M11. Released types show the wrong details in the review.** App/`AppModel.swift:563-581`, CLI/`ApplyCommands.swift:22-32`. *Reproduced (extension choice), Code (labels).* The window tests a release with macOS's preferred extension, which is `.cp` for C++, so it can show "No App". A release can be labelled "lock in", line 567 compares names without ignoring case, and the command line always says "macOS default" even when a specific app returns. **Fix:** build one description in Core and use it in both places.

✅ **M12. Several messages are wrong.** *Code.*

| Where | Says | Actually |
|---|---|---|
| App/`AppModel.swift:132-136` | Files "keep opening in the app it uses now" | A managed type goes back to its earlier app. |
| App/`Sheets.swift:60,76` | Released types "will open in a different app" | They may open in the same one. |
| App/`Sheets.swift:226-228` | "Every file type now opens with the app you chose" | Also shown after Reset All. Releases are never checked (Plat/`Engine.swift:185`). |
| App/`Sheets.swift:283-284` | "Your previous settings are saved in a snapshot" | Also shown when the snapshot itself failed. |
| App/`Sheets.swift:65-67,100-102` | Nothing will change | Also shown when planning failed; Apply stays enabled. |
| App/`Sheets.swift:378` | "Everything FileRouter changed is back" | Only the last apply was undone. |
| App/`MainView.swift:285` | Names the category's app | The warning may be about an extension with its own app. |
| App/`MainView.swift:375` | "Reset All to macOS Defaults" | It restores earlier settings. Cancel also leaves everything reset in the window. |

## Window behaviour

✅ **M13. Refreshes can finish out of order.** App/`AppModel.swift:519-550`. *Code.* An older refresh can replace newer results, and Refresh in the menu is never disabled. The helper retry also holds back *all* results for up to 4 seconds. **Fix:** cancel the previous refresh, show results at once, and recheck only files without an extension in a separate task. This also answers the retry question in `AUDIT.md` §4.

✅ **M14. Each click does slow work on the main thread.** App/`AppModel.swift:510-517,552-561,629-640,685-689,748-785`. *Measured in the test copy.* Each change makes a new plan from disk: 30 ms with this Mac's 5 undo records and 101 ms with 100. That is a visible stutter as the history grows. Icon drawing, undo loading and a half-second pause in Refresh Finder Icons also run there. **Fix:** keep the undo and settings data in memory, and move file work off the main thread.

✅ **M15. Unapplied choices are lost without warning.** App/`AppModel.swift:506,653`, App/`FileRouterApp.swift:6`. *Code.* Undo and closing the window both discard them. **Fix:** ask first.

✅ **M16. Alerts may not appear while a sheet is open.** App/`MainView.swift:55-68`. *Needs a Mac test.* Errors from Ask macOS… and Refresh Finder Icons could be missed. **Fix:** show errors inside the open sheet.

✅ **M17. VoiceOver labels are missing.** *Code. What VoiceOver actually says needs a Mac test.*
- App/`Components.swift:81-102`: the app menu has an empty label.
- App/`MainView.swift:418-425`: the remove button is an icon only.
- App/`MainView.swift:117-134`: the warning count, waiting dot and lock have no spoken label.

Sheets also need at least 860×620, while the window can be 820×560. **Fix:** add labels such as "Remove .tf" and "3 extensions need attention", and reduce the sheet's minimum size.

## Helper

✅ **M18. Helper registration isn't checked.** Plat/`Engine.swift:170-179`, `:139`. *Code.* The result of `LSRegisterURL` is ignored, and nothing checks again after the 12-second wait. The helper is also required when only unrelated types change, so a missing helper blocks everything. Running the app from `build/` or a temporary macOS location may register a path that later disappears (*needs a Mac test*). **Fix:** check the result and the registered path, require the helper only when `public.data` changes, and ask the user to move the app to Applications.

✅ **M19. The helper can freeze or reveal details in the log.** Helper/`HelperApp.swift:50,81,96-104`, Plat/`ConfigStore.swift:46-59`. *Code for the log and the main-thread read; the freeze needs a Mac test.* It reads files on the main thread, so a pipe or an unresponsive network disk can block it. `error.localizedDescription` is logged publicly (lines 81 and 101) and may contain a file name. A broken config is handled by pretending the helper is the editor, so the loop guard shows the file; that is hard to follow and can log a misleading second reason. **Fix:** read only regular files, off the main thread and with a time limit; log errors as private; add a separate "broken config" reason.

✅ **M20. A stuck child process blocks forever.** Plat/`Probes.swift:27-46`. *Code.* There is no time limit, and the exit status is ignored. **Fix:** add a time limit and report failure separately from "no app".

## Command line and scripts

✅ **M21. The command line accepts mistakes and hides failures.** *Code.*
- CLI/`Support.swift:14-18`: unknown options are ignored, so `apply --yes --dry-run` really applies. `snapshot --help` creates a snapshot.
- CLI/`ApplyCommands.swift:53-60`: `apply` reports success (exit code 0) when some changes failed.
- CLI/`ApplyCommands.swift:48`: `apply` stops early when only the managed set changed.
- CLI/`ApplyCommands.swift:75`: `groups` hides config errors. Line 81 cuts `.sparseimage` to `.sparseimag`.

**Fix:** reject unknown options, add `--help` to every command, and use non-zero exit codes for failures.

✅ **M22. Install and build scripts can leave no working app.** *Code.*
- `scripts/install.sh:24-25` deletes the installed app before copying the new one.
- `scripts/install.sh:33-34` waits 2 seconds after registering. `MACOS-NOTES.md` says 12 before an `lsd` restart, and the app then skips its own wait because the helper looks registered.
- `scripts/bundle.sh:32` deletes the last good build first.
- `scripts/deploy.sh` doesn't run the tests.

**Fix:** build and copy to a temporary name, then swap. Wait the full time. Run the tests before deploying.

✅ **M23. A test script deletes any folder you name.** `scripts/make-test-files.sh:4-5`. *Code.* It runs `rm -rf` on its argument. **Fix:** refuse existing folders unless the script created them.

---

# Low / style

## ✅ L1. Small bugs

- **Text detection** (Core/`Sniffer.swift`), *Reproduced*:
  - 11.3% of random 32-byte files count as text.
  - The bytes `01 02 03` count as text, because the UTF-8 check runs before the control-byte check.
  - UTF-16 without a marker counts as binary, and so does a text file with one zero byte.
  - A PDF header made only of text counts as text. Check known file signatures first.
- **Dates:** the undo history drops fractions of a second, so an entry with a fractional date isn't restored exactly. *Reproduced.*
- **Undo with only conflicts** uses up the record and reverts nothing. *Reproduced.*
- **Snapshot names** use local time, so a clock change can delete the wrong one (Plat/`SnapshotStore.swift:107-112`).
- **`filerouter snapshot`** also creates `initial`, before the user has applied anything.
- **Restarting `lsd`** fails if it isn't running at that moment. *Reviewer.*
- **The lock file** has no `O_CLOEXEC`, so child processes can inherit it. *Reviewer.*
- **Very large numbers** and 32-bit decimals in `PlistValue` may not be kept exactly. *Reviewer.*
- **The config `version`** is never checked.
- **Icons** stay cached after an apply until the app restarts.
- **Discard** is enabled in the menu when there is nothing to discard (`FileRouterApp.swift:39`), unlike in the window (`MainView.swift:578`).
- **Choosing an app with no bundle ID** does nothing and gives no message (`AppModel.swift:487`).
- **Refresh Finder Icons** ignores a failed `killall` (`AppModel.swift:679-686`).

## ✅ L2. Wording

- "No app opens it yet" appears before the first load finishes.
- The helper note promises registration even when the category is Not Set (`MainView.swift:539`).
- `+` is allowed in extensions, but the message lists only letters, numbers, `-` and `_` (`Sheets.swift:456`).
- "A few seconds" can be about 30 (`Sheets.swift:204`).
- Raw Swift errors are shown to the user (`AppModel.swift:559,604,638,656`).
- "Nothing else is affected" isn't quite true when Finder restarts (`AppModel.swift:671`).
- Names vary: "Refresh File Icons" and "Refresh Finder Icons…", "Group" and "Category".

## ✅ L3. Code that can be removed or merged

Search for each name again before deleting it. *Reviewer; a search confirmed `nowLine`, `showsDriftBanner`, `extensionsLine`, `isExpanded` and `setExpanded` appear only where they are defined.*

- **Unused in App:** `nowLine`, `showsDriftBanner`, `extensionsLine`, `expanded`/`isExpanded`/`setExpanded`, `Health.matching`/`total`.
- **Unused elsewhere:** `step()` in the CLI, `ApplyReport.registeredHelper`, `CommitResult.written`, `Conflict.expected`, `Snapshot.osVersion`.
- **Used only by tests:** `UndoPlan.alreadyReverted`, `Change.inverse`.
- **Has no effect:** the `actual` parameter of `Engine.plan` and `Engine.apply`; `isAlreadyEffective`, which always returns false; the parameters `restartLSD(settle:)`, `candidates(limit:)` and `FileHead.read(limit:)`.
- **Written twice:** `Resolvers.child` and `resolveInChild`; `Probes.url` and `makeProbe` (CLI/`Support.swift:46-82`); change descriptions (M11); `AppBadge` and `UsageBadge`; the TextEdit ID (`AppDirectory.swift:44`).

## ✅ L4. Structure

- `AppModel.swift` is 786 lines and handles loading, editing, status, apply, undo, Finder and icons. Move status logic to Core, and icons and Finder to their own files.
- One developer's setup is in the product: `local.open-in-zed` (CLI/`ReadCommands.swift:41-43`, `SelfTest.swift:107-112`) and Zed as the default editor (Core/`Config.swift:14`). See D3 and D4.
- The "original app" option for non-text files always means TextEdit. Rename it or make it real.
- There are two compiler warnings about capturing `self` (`AppModel.swift:598,650`).

## ✅ L5. Tests

- These don't fully test what their names say: `readOnlyGroupsAreNeverSet` (`DesiredTests.swift:57-62`), `applyThenInverseRestoresExactly` (`PlannerTests.swift:73-81`) and `configRoundTripsAllFields` (`DesiredTests.swift:113`).
- `HelperLogicTests.swift:55` uses random data without a fixed seed, so a failure can't be repeated.
- **Safe to add now, with a temporary folder:** `ConfigStore`, `SnapshotStore`, `JournalStore` and `WriteLock`; shared types; uppercase, empty and alias extensions.
- **Only after C8:** anything that uses `Engine`, `Committer` or `HandlerStore.write`.

## ✅ L6. Documentation

- **README:**
  - It says 21 categories. The code has 20, with 191 extensions. `DESIGN.md:495` has the same mistake.
  - Line 29 names `FileRouter-1.0.zip`; the version is 1.1.0.
  - Line 19 doesn't say where the command is: `/Applications/FileRouter.app/Contents/Helpers/filerouter`.
  - Line 56 gives incomplete removal advice. One Undo reverses only the last apply, and extensions with their own app stay set when a category becomes Not Set. Suggest Reset All, then Apply.
- **DESIGN.md:**
  - It describes things that don't exist: `doctor`, `FileRouterPlatformTests`, `HandlerFile.swift`, `original-handlers.json`, `UNINSTALL.txt`, and the config keys `noExtensionFiles` and `extensions`.
  - It gives Undo as ⌘Z; it is ⌥⌘Z.
  - It has no entry for 1.1.
- `NSHumanReadableCopyright` contains a tagline instead of a copyright notice.
- `bundle.sh:17-22,29` (*Reviewer*) and `install.sh:16-22` (*Code*) contain leftovers from older layouts.

---

# Results for the `AUDIT.md` checklist

| Section | Holds | Doesn't hold, or only partly |
|---|---|---|
| **1. Writing settings** | Read and write split (known small race); only `LSHandlers` is written; other entries are kept; snapshots are checked before apply and undo; one restart after a successful apply | Errors treated as empty (M1); lock and snapshot skipped by Ask macOS… (H9); `restore` (M4); no restart after some failures (C1); registration not checked (M18) |
| **2. Planning and undo** | `Undo.plan` leaves others' changes alone; `initial` isn't overwritten while it exists; the managed set stays right after several applies and undos; lock-in labels are right for chosen apps | Release (C6, H1); shared types (H6); read-only group and forbidden types (C7); config restore (C2, C3, H2, H3); labels on releases (M11) |
| **3. Helper** | Never opens with the default app or itself; never runs files; fallbacks work; malformed config shows files in Finder; no exit race found | Unreadable config (C5); text detection (L1); logging and blocking reads (M19) |
| **4. Window** | No `@State` macro; Finder refresh asks first and affects only the current user; the guide shows once; Ask macOS… never touches `public.data` | Status differs from the plan (H6, H7, M7–M9); main-thread work (M14); retry (M13); Ask macOS… offered for undeclared types (H9); accessibility (M17) |
| **5. Packaging** | All items: the installed app matches `build/`, signatures verify, the command-line tool is in `Helpers`, bundle IDs are correct | Script safety is separate (M22) |

# What was checked

- Five egm plugin reviewers read the code. Their reports were merged, and the most serious claims were then reproduced or checked in the code.
- `scripts/test.sh`: 43 tests in 8 suites passed.
- Clean debug and release builds of a separate copy succeeded, with the two warnings in L4 and the known build-system notice.
- `filerouter status`, `plan` and `groups` were run on this Mac. The plan reported nothing to change.
- `codesign --verify --deep --strict` passed. The scripts have no shell syntax errors; `shellcheck` isn't installed, so it wasn't run.

**Not checked:** a real apply, undo, restore or Ask macOS… on this Mac; the window with VoiceOver; menu commands during a real apply; macOS 26; Intel Macs. The known weak spots in `AUDIT.md` §6 are not repeated as findings.
