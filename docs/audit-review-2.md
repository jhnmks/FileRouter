# FileRouter review 2: the 1.3 features

Reviewed 28 December 2026, version 1.3 (commit `0cda1f1`), covering everything added since 1.2 (`f67b0f7`): the six items in `docs/ROADMAP.md`. No file types were changed on this Mac during the review.

**Status: ✅ all fixed** (29 December 2026, released in 1.4). Every C, H, M and L finding and every B suggestion is done; one part of L14 can't be done (reason in its row). The decisions D1–D5 were built as recommended. 168 tests pass and the app is deployed. What still needs a check by hand is under [Not tested](#what-was-checked-and-what-wasnt). The new behaviour is described in `docs/DESIGN.md` section 16; draft release notes are in `docs/release-notes-1.4.md`.

The original handoff text follows. The owner asked for all the findings to be fixed.

**Totals:** 2 Critical, 8 High, 17 Medium, 20 Low, and 14 suggestions for better code.

**In short:** the riskiest part of 1.3 is uninstalling. It can refuse for no good reason, forget the user's choices, or report success while types are still set. The Homebrew cask deletes the app even when that step fails, and runs it on every upgrade. Fix C1 and C2 before the next cask release.

## Read this before fixing anything

**Scope:** fix C1–C2, H1–H8, M1–M17 and L1–L20, and do B1–B14 where they fit. Use the recommendations under [Decisions](#decisions) for D1–D5.

**Read first:** `AGENTS.md`, `docs/MACOS-NOTES.md` (section 4 has the safety rules) and `docs/DESIGN.md`. Then read the finding here, and its entry in [Notes for the fixes](#notes-for-the-fixes).

**Never do these on the owner's Mac without asking first**

- Run `filerouter apply`, `undo`, `restore`, `finish`, `selftest` or `prepare-uninstall`, or click Apply, Undo, Finish or Uninstall in the window. They change the owner's real file types. Read-only commands are fine: `status`, `list`, `plan`, `groups`, `why <file>`, `snapshots`.
- Run `brew uninstall` or `brew upgrade` for FileRouter. Both change file types.
- Delete the LaunchServices settings, `~/Library/Application Support/FileRouter/` or `~/.config/filerouter/config.json`.

**How to work**

1. Work through the [fix order](#suggested-fix-order) in batches. Line numbers match commit `0cda1f1` and will drift, so search for the function name too.
2. Write the failing test first, then the fix. Tests use `Sandbox` (`Tests/FileRouterPlatformTests/Sandbox.swift`): temporary settings and stubbed macOS calls. Many findings already have a [reproduction](#reproductions) to start from.
3. Run `scripts/test.sh` (one suite: `scripts/test.sh --filter Name`). Only Command Line Tools are installed, not Xcode.
4. After every change to the app, run `scripts/deploy.sh`. It tests, builds `build/FileRouter.app`, installs to `/Applications` and relaunches. The owner wants this every time, so don't ask. Keep the build output where it is.
5. In code comments and commits write "review 2, H3", because "audit H3" already means the first report.
6. Commit, push or release only when the owner asks. Don't push to the separate tap repository (`jhnmks/homebrew-tap`), which is what users install from.
7. In `packaging/homebrew/Casks/filerouter.rb`, keep `version` and `sha256` at 1.3 until a new release exists. The stricter cask (C2) must be published together with the release that fixes C1. With 1.3's app it would leave users unable to uninstall.

**Done means**

- Each fixed heading is marked `## ✅ C1. …`, as in `docs/AUDIT-REPORT.md`, and each finished L and B row has a ✅ by its ID. Anything skipped has a one-line reason.
- Every item under [Tests to add](#tests-to-add) has a real test, all tests pass, and the app is deployed.
- `README.md`, the in-app guide, `docs/DESIGN.md` (new section for these fixes), `docs/MACOS-NOTES.md` and the cask texts match the new behaviour.
- `docs/review-2-repro/` is deleted once real tests cover it.
- The owner gets a list of what still needs a check by hand (see [Not tested](#what-was-checked-and-what-wasnt)).

**Paths:** Core = `Sources/FileRouterCore`, Plat = `Sources/FileRouterPlatform`, App = `Sources/FileRouterApp`, Helper = `Sources/FileRouterHelper`, CLI = `Sources/filerouter`.

| Evidence | Meaning |
|---|---|
| **Reproduced** | Run in a separate copy of the repo, with temporary settings files and stubbed macOS calls |
| **Code** | Follows from reading the code; not run |
| **Needs a Mac test** | Depends on the real window, Finder or macOS, which were not exercised |

"Since" says whether 1.3 introduced the problem, made an older one worse, or only contains it.

## Suggested fix order

1. **Uninstall:** C1, H1, H2, H3, H4. One new engine function (B1) covers most of it.
2. **The cask:** C2, M1, and the missing error text (M2).
3. **The helper's location:** H5, H6.
4. **The Finder service:** H7, M3, M4, M5, M6.
5. **`.ts` files:** H8, M7, M8, M9.
6. **Undo Back to Here:** M10, M11.
7. **Status, texts, docs and cleanups:** the rest.

## Decisions

The owner was told the fixes would follow these recommendations, and then said to fix everything. They didn't answer each one separately. Build the recommendations, and list D1–D5 in your final summary so the owner can object. D2 and D3 are the ones users will notice most.

| # | Question | Recommendation |
|---|---|---|
| D1 | Should a failed release stop `brew uninstall` and `brew upgrade`? | Yes, but only if something still points at the helper, and only after C1 is fixed. Otherwise users get stuck. |
| D2 | Should `brew upgrade` keep resetting file types? Homebrew gives the script no supported way to tell an upgrade from an uninstall. | Accept it for now, but make re-applying one click with a clear message (M12). |
| D3 | When the Finder service is used on a `.ts` file, should it set the Source Code app, or send all `.ts` files to one app? | Ask in the panel: "TypeScript files", "Video files" or "All `.ts` files". Default to what the clicked file is. |
| D4 | What should happen to a `.ts` file that is neither text nor recognisable video, or can't be read? | Follow the existing "files that aren't text" setting. |
| D5 | May a second copy of FileRouter take over the helper just by being opened? | No. Only if the registered copy is gone, or the user agrees. |

---

# Critical

## ✅ C1. Uninstall refuses although everything went back, and forgets the user's choices

- **Where:** Plat/`Engine.swift:60-64`, `553-555`, `572`
- **Type:** bug. **Evidence:** Reproduced. **Since:** 1.3.
- **What goes wrong:** After putting the old settings back, FileRouter checks which app opens each type. The check is wrong in two ordinary cases:
  - **The chosen app is also macOS's own choice.** With FileRouter's entry gone, the type still opens in that app, and this counts as a failure.
  - **The app used before FileRouter has been deleted.** macOS opens another app, and this also counts as a failure.

  Uninstall waits 15 seconds and says the types "didn't go back", although the settings on disk are exactly right. By then the settings file has been emptied, and the choices are written back only on success. In the first case, a second try reports success and "keeps" a file with no choices in it. In both cases the choices are lost, although **Undo Last Apply** should still bring them back (Code), because the record holds the old file.
- **Likelihood:** high. It takes only one type where the chosen app is also what macOS would pick, which is common for code types on a Mac with few editors.
- **Fix:** decide success by comparing the settings on disk with what they should be. Report the "which app opens it" check as a warning only. Don't touch the settings file while releasing (B1).
- **Test:** release a type whose own macOS default is the same app, and one whose old app is gone. Both must succeed on the first try with the choices unchanged.

## ✅ C2. Homebrew deletes the app even when the file types could not be put back

- **Where:** `packaging/homebrew/Casks/filerouter.rb:25-39`
- **Type:** bug that breaks safety rule 9 (`MACOS-NOTES.md:59`). **Evidence:** Code, checked against Homebrew 7.0.22's source. `brew` itself was not run. **Since:** 1.3.
- **What goes wrong:** If `prepare-uninstall` fails, the script prints a message and carries on, and `must_succeed: false` ignores any other failure. Homebrew then deletes the app. Files without an extension and `.ts` files are left pointing at a helper that no longer exists. The message tells the user to open the app that is being deleted. With `--zap`, the history needed for repair goes too.
  - C1, H1, H4 and M1 all lead here.
  - `brew upgrade` runs the same step. It uses the **installed** version's cask, so upgrading away from 1.3 runs 1.3's own code, and a fix in 1.4 can't help that first upgrade.
  - If the app isn't in the cask's folder (for example, the user moved it), the script does nothing and says nothing.
  - If the window doesn't quit within 10 seconds, for example because it is asking about unapplied changes, Homebrew only warns and continues.
- **Likelihood:** medium per upgrade, because C1 is common.
- **Fix:**
  1. Fix C1 first.
  2. Make `prepare-uninstall` return an error only when something still points at the helper, and let that error stop Homebrew (D1).
  3. Correct the message: what is wrong, and what to do before trying again.
  4. In 1.4, look for the "emptied choices" state left by 1.3 and offer to restore them from the history. Mention it in the release notes.
- **Test:** `prepare-uninstall` exit codes for: all released, nothing to release, helper still in use, settings locked, settings file broken.

---

# High

## ✅ H1. After an unfinished change, uninstall says it worked but leaves types set

- **Where:** Plat/`Engine.swift:548-574`, `356-358`
- **Type:** bug. **Evidence:** Reproduced. **Since:** the unfinished states are older; uninstall is new.
- **What goes wrong:** Uninstall never checks for an unfinished record. Three results:
  - An apply wrote the settings but failed before saving its ownership list. Uninstall then reported success with 2 types put back, and **17 types still set** by FileRouter.
  - An older unfinished change was finished after a newer apply. All 17 types were then treated as "changed by another app" and skipped.
  - An unfinished record survived uninstall. After reinstalling, clicking **Finish** set all 17 types again.
- **Likelihood:** low, but the user is told everything is back.
- **Fix:** finish or undo an unfinished record before uninstalling, or refuse and explain. Block a new apply while one is unfinished.
- **Test:** make the ownership save fail on a *second* apply, then uninstall. Nothing written by FileRouter may remain.

## ✅ H2. Undo after a reinstall or upgrade wipes the choices, with no backup

- **Where:** Plat/`Engine.swift:265`, `355`, `572`, `761-769`
- **Type:** bug. **Evidence:** Reproduced. **Since:** 1.3.
- **What goes wrong:** Uninstall puts the settings file back, but `applied-config.json` still holds the emptied version. The next apply records that empty version as "the choices before". So upgrade, Review and Apply, then **Undo Last Apply** replaces the settings file with an empty one. No backup is made, because the file matches what was applied.
- **Likelihood:** medium. It is the documented upgrade path plus one Undo.
- **Fix:** record the real settings file and the applied choices separately, and restore the real file on Undo.
- **Test:** apply, uninstall, apply, undo. The choices must be unchanged.

## ✅ H3. Trying again after a failed LaunchServices restart skips the restart

- **Where:** uninstall: Plat/`Engine.swift:292-294`, `553`. Undo: `749-787` (condition at `780`)
- **Type:** bug. **Evidence:** Reproduced for both. **Since:** uninstall is new; the undo part is older.
- **What goes wrong:** The settings are written, then restarting `lsd` fails. On the second try there is nothing left to write, so no restart is attempted, and FileRouter reports success after 0 restarts. macOS keeps using the old settings until `lsd` next restarts. Uninstall also removes the app at that point.
- **Likelihood:** low.
- **Fix:** save "restart needed" before the restart, for undo and uninstall as apply already does, and clear it only after a successful restart.
- **Test:** make the first restart fail and try again. Exactly one successful restart must follow.

## ✅ H4. If FileRouter lost track of a helper entry, uninstall can never succeed

- **Where:** Plat/`Engine.swift:557-560`
- **Type:** bug. **Evidence:** Reproduced. **Since:** 1.3.
- **What goes wrong:** The helper can be set for a type that isn't in FileRouter's own list, for example after `filerouter restore <id>` or if the state folder was deleted. Uninstall then finds the entry, refuses, and says "Try again, or use Undo". Trying again gives the same error, and there is nothing to undo.
- **Likelihood:** low, but there is no way out in the app, and through Homebrew it becomes C2.
- **Fix:** list these types in the review as "goes back to macOS's choice" and remove FileRouter's entry. An entry naming the helper is always FileRouter's.
- **Test:** a helper entry with an empty ownership list must be released.

## ✅ H5. If FileRouter is moved, `.ts` files are not repaired

- **Where:** Plat/`Engine.swift:431-434`, App/`AppModel.swift:210-223`, `700-719`
- **Type:** bug. **Evidence:** Reproduced. **Since:** 1.3. The two roadmap items were not joined up.
- **What goes wrong:** The moved-app check only looks for "files without an extension". If the user manages Source Code but not files without an extension, the helper stays registered at the old place and `.ts` files may not open. The notices and the short recheck after a restart have the same gap.
- **Likelihood:** medium for people who move the app.
- **Fix:** ask one shared question everywhere: "which types use the helper?" (B2). Name those types in the notice.
- **Test:** only `.ts` points at the helper, and the registered helper is elsewhere. The repair must run.

## ✅ H6. Opening another copy takes over the helper, even from a temporary place

- **Where:** Plat/`Engine.swift:428-453`, App/`AppModel.swift:214-218`
- **Type:** bug. **Evidence:** Reproduced. **Since:** 1.3.
- **What goes wrong:**
  - Opening a second copy, such as `build/FileRouter.app`, registers its helper although the installed one is fine. The notice then says the other copy, which may be the one in Applications, can be deleted.
  - The check for temporary places accepts `/tmp`, `/private/tmp`, `/var/folders/…` and the Trash. The `/private/var/folders/` test never matches, because the path has already lost its `/private` part.
  - The result isn't checked: "registered" is reported without confirming that macOS now uses this copy.
- **Likelihood:** medium for the owner, who has both `build/` and the installed copy. Low for others.
- **Fix:** take over only if the registered helper is gone (D5). Compare paths without `/private` on both sides and refuse temporary folders and the Trash. Check `isCurrent` afterwards. Never suggest deleting the copy in Applications.
- **Test:** second copy with the first present; each temporary place; registration accepted but not effective.

## ✅ H7. A broken settings file plus the Finder service can lead to releasing everything

- **Where:** App/`AppModel+Apply.swift:336-382`, `50-55`, App/`AppModel.swift:554-566`, `625-638`
- **Type:** bug. **Evidence:** Code. **Since:** 1.3.
- **What goes wrong:** While the settings file is broken, the window holds empty choices and blocks planning. The Finder service doesn't check this and adds one choice to the empty set. When the file is fixed, FileRouter keeps the "unapplied edits": nothing except that one choice. The next review then lists every other type as going back, and applying it also empties the settings file.
- **Likelihood:** low. The review does show it, but it looks like an ordinary review.
- **Fix:** the Finder service must refuse while the settings file has a problem, and open the window at the existing repair options.
- **Test:** broken file, quick choice, repair the file. The choices must equal the file.

## ✅ H8. `.ts` video can open in a text editor

- **Where:** Core/`Router.swift:71-88`, Core/`Sniffer.swift:51-58`, Helper/`HelperApp.swift:128-155`
- **Type:** bug. **Evidence:** Reproduced, except the last point (Code, plus the app order read on this Mac). **Since:** 1.3.
- **What goes wrong:**
  - If the chosen Video app isn't installed, video opens in **TextEdit**.
  - A recording that starts in the middle of a packet isn't recognised as video and goes to the Source Code app. Recordings cut from a broadcast often start this way.
  - Files that are neither text nor video, and files that can't be read, also go to the Source Code app.
  - With no Video app chosen, the helper uses the *first app macOS lists*. On this Mac the order is IINA, Zed, QuickTime Player. Without IINA, video would open in Zed.
- **Likelihood:** medium for people with `.ts` recordings.
- **Fix:**
  1. Look for the sync byte at any of the first 188 (or 192) positions.
  2. For video, fall back to the app that opened `.ts` before FileRouter, then macOS's app for `public.movie`, then showing the file in Finder. Never a text editor.
  3. Handle other files as decided in D4.
- **Test:** missing Video app; a stream cut at byte 50; binary; unreadable; TypeScript that happens to contain many `G` characters.

---

# Medium

## ✅ M1. A settings file with a mistake blocks uninstalling completely

- **Where:** Plat/`Engine.swift:266`, Plat/`ConfigStore.swift:87-88`, CLI/`ApplyCommands.swift:118-122`
- **Evidence:** Reproduced. **Since:** 1.3.
- **What goes wrong:** Uninstall is planned as "apply an empty configuration", so it needs to read a file it doesn't use. The window can't start it. The command line refuses and sends the user to the window, which can't do it either. Through Homebrew this becomes C2. The only way out is **Start Over**.
- **Fix:** release from the ownership list and leave the settings file alone (B1).

## ✅ M2. Uninstall errors show a technical message

- **Where:** App/`AppModel.swift:766-778`, Plat/`Engine.swift:534-543`
- **Evidence:** Reproduced. **Since:** 1.3.
- **What goes wrong:** The window shows "The operation couldn't be completed. (FileRouterPlatform.Engine.UninstallError error 0.)", because `friendly` has no case for this error. If the write wasn't exact but no type failed, the real text starts with " didn't go back…", with no name in front.
- **Fix:** give FileRouter's errors one shared protocol (B8) and handle the empty list.

## ✅ M3. The Finder service replaces whatever sheet is open

- **Where:** App/`AppModel+Apply.swift:336-361`
- **Evidence:** Code. **Since:** 1.3.
- **What goes wrong:** Only "busy" is checked. The service can replace the "didn't finish" recovery sheet, the first-run guide (already marked as shown), the uninstall review, or the Stop Managing All review. In the last case the choices are temporarily empty, so the one-file change is added to "release everything".
- **Fix:** one `canStart` check for every flow (B5).

## ✅ M4. Cancelling a Finder choice keeps it, and other edits are mixed in

- **Where:** App/`AppModel+Apply.swift:162-169`, `365-382`
- **Evidence:** Code. **Since:** 1.3.
- **What goes wrong:** After choosing an app and cancelling the review, the choice, and any newly added extension, stays in the window as an unapplied change. If the window already had unapplied edits, they appear in the review of what looks like a change to one file kind.
- **Fix:** plan from the *saved* choices plus this one, and drop it on Cancel. Keep the window's other edits separate.

## ✅ M5. The Finder service can use the wrong file or app

- **Where:** App/`QuickChooseSheet.swift:9-17`, App/`FileRouterApp.swift:35-43`
- **Evidence:** Code for the first and third points; the others Need a Mac test. **Since:** 1.3.
- **What goes wrong:**
  - With several files selected, only the first is used, and nothing says so.
  - A second request while the panel is open may show the new file with the app picked for the previous one, because the panel's state isn't reset.
  - If the service starts FileRouter, the review can open before the settings are loaded. It then says nothing changes.
  - `Color.clear.onAppear { closeFlow() }` may close the review that has just opened.
- **Fix:** carry the file inside the flow (`.quickChoose(target)`), reset the panel per file, wait for loading, and either handle all selected kinds or say which one is used.

## ✅ M6. The Finder service on `.ts` turns off the video check, while the panel suggests otherwise

- **Where:** App/`AppModel+Apply.swift:377`, Core/`Desired.swift:55-57`, Core/`Catalog.swift:133`, App/`QuickChooseSheet.swift:74`
- **Evidence:** Reproduced. **Since:** 1.3.
- **What goes wrong:** Choosing an app for a `.ts` file gives `.ts` its own app. All `.ts` files, video included, then open in it. The warning in the panel describes the per-file check, which no longer applies.
- **Fix:** see D3. At least show the correct warning for this action, here and in the main window.

## ✅ M7. If the Source Code app is missing, `.ts` is still changed and nothing warns

- **Where:** Plat/`Engine.swift:235-242`, Core/`Status.swift:65`
- **Evidence:** Reproduced. **Since:** 1.3.
- **What goes wrong:** FileRouter leaves types alone when their chosen app isn't installed. For `.ts` it checks the helper instead of the real app. In the test 39 types were left alone, while `.ts` was still pointed at the helper and not marked.
- **Fix:** check the app the helper would forward to (B3).

## ✅ M8. The helper's 3-second read limit doesn't work

- **Where:** Helper/`HelperApp.swift:128-144`
- **Evidence:** Reproduced with the same code pattern: a 9-second read was given up after 9 seconds. **Since:** older; 1.3 uses it for `.ts` too.
- **What goes wrong:** A task group waits for all its tasks before returning, and file reading can't be cancelled. A file on a slow network disk or in iCloud holds the helper until the read ends.
- **Fix:** use a continuation that is resumed once, by whichever finishes first.

## ✅ M9. Source Code can't be applied if the helper can't be registered

- **Where:** Plat/`Engine.swift:296-301`
- **Evidence:** Reproduced. **Since:** 1.3, a side effect of `.ts` routing.
- **What goes wrong:** Choosing an app for Source Code now needs the helper. If macOS doesn't register it, the *whole* apply fails after about 12 seconds, including PDF or image changes that don't need it.
- **Fix:** leave only the helper's types out, apply the rest, and say so in the result.

## ✅ M10. Undo Back to Here restarts macOS's service once per change and can remove all snapshots

- **Where:** Plat/`Engine.swift:704-727`
- **Evidence:** Reproduced. **Since:** 1.3.
- **What goes wrong:** Each change is undone separately. Undoing 5 changes caused 5 `lsd` restarts, and listed 85 "put back" rows for 17 types. `MACOS-NOTES.md:42` says to restart once per batch, because repeated restarts cause false failures. Undoing 22 changes also saved 22 snapshots, which pushed out every earlier snapshot except `initial`.
- **Fix:** work out one combined change: one snapshot, one write, one restart, one check (B4).

## ✅ M11. If Undo Back to Here fails halfway, the result says nothing about what was undone

- **Where:** Plat/`Engine.swift:716-726`
- **Evidence:** Code. **Since:** 1.3.
- **What goes wrong:** When one step throws, the report of the steps already done is lost. If several steps made a backup of the settings file, only the last is shown, although the first holds the user's latest edits. It also continues after a write that didn't read back exactly; the command line's undo doesn't check that at all.
- **Fix:** B4 removes most of this. Otherwise return the partial report with the error, and list every backup.

## ✅ M12. After an upgrade, types are shown as taken over by other apps

- **Where:** Core/`Status.swift:55-77`
- **Evidence:** Reproduced; the wrong sentence is Code. **Since:** 1.3.
- **What goes wrong:** After `brew upgrade`, every type FileRouter released itself is shown as changed by something else, instead of "not applied yet". `.ts` shows the same after going from 1.2 to 1.3. The text can even read "Opens in Zed, not Zed".
- **Fix:** compare with what was last *applied* (`applied-config.json` and the ownership list), not with the saved file. After an upgrade show one message: "FileRouter was updated. Apply your choices again."

## ✅ M13. Correct undos can be reported as 18 failures

- **Where:** Plat/`Engine.swift:60-64`, `790`
- **Evidence:** Reproduced. **Since:** older; the same check as C1.
- **What goes wrong:** Applying an app that was already the default, then undoing it, waited 15 seconds and reported 18 failures, although the settings were exactly right. The result sheet tells the user to click Refresh, which can't help.
- **Fix:** the same as C1.

## ✅ M14. After uninstalling, the window can still change file types

- **Where:** App/`AppModel+Apply.swift:209-244`, `121-136`, `248`, `336`
- **Evidence:** Code. **Since:** 1.3.
- **What goes wrong:** When the "Uninstalled" sheet is open, Undo, History and the Finder service aren't blocked. They could point types at the helper that is now in the Trash.
- **Fix:** set an "uninstalled" state that blocks everything except Quit, and quit when the sheet closes.

## ✅ M15. "Discard Changes" doesn't discard, and two flows can start at once

- **Where:** App/`AppModel+Apply.swift:111-119`, `124-135`, `179-191`
- **Evidence:** Code. **Since:** 1.3 uses it for uninstall; the pattern is older.
- **What goes wrong:** The dialog returns "yes" but leaves the edits in place, so FileRouter asks again when quitting. If Uninstall is started from an unapplied "release everything" state and then cancelled, every category can stay on Not Set in the window. Also, "busy" is checked before the preview is loaded but not after, so another flow may have started meanwhile.
- **Fix:** discard for real when the user agrees, and check `canStart` again after waiting.

## ✅ M16. Deleting data with a linked settings file breaks the next install

- **Where:** Plat/`ConfigStore.swift:110-117`, Plat/`Engine.swift:563-569`
- **Evidence:** Reproduced. Undoing the first ever apply does the same (Code). **Since:** older; 1.3 adds a new way to reach it.
- **What goes wrong:** If `config.json` is a link into a dotfiles folder, the real file is deleted and a dead link stays. After reinstalling, FileRouter reports an error instead of starting fresh. The history is deleted before the settings file, so a failure in between leaves nothing to undo with.
- **Also:** **Start Over** has the same fault (Code). `ConfigStore.backupAndRemove()` (`141-146`) deletes the linked file itself and leaves the dead link. Reading then fails, and a second Start Over fails too, because there is nothing left to copy.
- **Fix:** remove the link and leave the dotfiles file, and tell the user where it is. Do this for deleting data, Start Over and undoing the first apply. Delete the history last.

## ✅ M17. Part of the uninstall runs without the lock

- **Where:** Plat/`Engine.swift:548-574`
- **Evidence:** Code. **Since:** 1.3.
- **What goes wrong:** Only the inner apply holds the write lock. Checking, unregistering, deleting data and writing the settings file back happen outside it, so the command line or another copy can apply something in between. Deleting the state folder also deletes the lock file itself.
- **Fix:** hold one lock for the whole operation (B1).

---

# Low

| ID | Where | Finding | Evidence |
|---|---|---|---|
| ✅ L1 | App/`MainView.swift:486-489` | The tooltip that explains Stop Managing All Types is on Uninstall FileRouter. | Code |
| ✅ L2 | App/`Sheets.swift:433-436` | After undoing several changes the result says "The last apply is reversed." | Code |
| ✅ L3 | App/`Sheets.swift:558-566`, App/`AppModel+Apply.swift:229-235` | If the app can't be moved to the Trash, the title still says "FileRouter Is Uninstalled" with a green tick. | Code |
| ✅ L4 | App/`Sheets.swift:543-545` | "FileRouter stops and removes nothing" isn't the whole truth: most types have already gone back by then. | Code |
| ✅ L5 | App/`Sheets.swift:539` | "Also delete my settings file and FileRouter's history" doesn't say that snapshots and settings backups go too. | Code |
| ✅ L6 | App/`Sheets.swift:549-550` | Pressing Return starts the uninstall. A destructive button shouldn't be the default. | Code |
| ✅ L7 | App/`Sheets.swift:280`, Core/`Status.swift:71-77`, `156-168` | Results and some statuses show "FileRouter Helper" for `.ts` instead of the app that really opens it. Changing only the Video app is described as a code change. | Code |
| ✅ L8 | App/`HistorySheet.swift:17-19` | "No changes yet." shows while the history loads, and also when it fails to load. | Code |
| ✅ L9 | App/`AppModel+Apply.swift:323-331` | History titles: "3 file types · and choices" reads badly, `.capitalized` changes names, an uninstall is called "Apply", and a file that only differs in formatting counts as changed choices. | Code |
| ✅ L10 | App/`HistorySheet.swift`, `docs/ROADMAP.md:7` | The roadmap promises "every past apply and undo". Undos aren't listed; the undone change is crossed out. Change one or the other. | Reproduced |
| ✅ L11 | App/`HistorySheet.swift:45` | "Restoring one overwrites everything since" isn't true for `initial`, which only releases FileRouter's types and clears the choices. | Code |
| ✅ L12 | Plat/`Engine.swift:773-774` | Undo with a conflict leaves a plan that is never empty, so the window keeps offering a review with nothing in it. | Reproduced |
| ✅ L13 | Plat/`Engine.swift:355` | Finishing an interrupted snapshot restore deletes `applied-config.json`. Older than 1.3. | Reproduced |
| ✅ L14 | Plat/`Engine.swift:792-795` | Undoing a restore, or a record from before 1.2, rebuilds the ownership list from the history, which keeps only 50 finished records. Older originals are forgotten. **Fixed for restores** (they now record the ownership list). Not possible for records from before 1.2: they hold no ownership data, so rebuilding from the history is the only option. | Code |
| ✅ L15 | Plat/`SystemHooks.swift:51-60` | If `lsregister` can't start, `waitUntilExit()` is still called, which may crash. A failure is ignored, and only this copy's helper is unregistered. | Code |
| ✅ L16 | CLI/`ApplyCommands.swift:105-150` | `prepare-uninstall` doesn't list skipped types when there are no changes, and then carries on without asking. | Code |
| ✅ L17 | App/`FileRouterApp.swift:35-43`, App/`AppModel+Apply.swift:337` | When busy, the Finder service opens a blocking alert inside the service call. Use `error.pointee`, as for "No file was selected". | Code |
| ✅ L18 | App/`QuickChooseSheet.swift:22`, `50-57` | The panel only offers apps macOS suggests. There is no "Other…", unlike the main window. For `.zig` and `.nomad` it offered two apps on this Mac. | Reproduced |
| ✅ L19 | App/`AppModel.swift:188`, cask `41-44` | The "guide already shown" preference is left behind by both uninstall and `--zap`. Also, uninstalling in the app leaves Homebrew listing the cask as installed; the last sheet should mention it. | Code |
| ✅ L20 | README, guide, docs | See the text list below. | Code |

**L20: texts that don't match what the app does**

- `README.md:13`, App/`GuideSheet.swift:37` and `docs/ROADMAP.md:9` say the Finder service works without the window. It opens the main window with a sheet on it.
- `README.md:12` and `GuideSheet.swift:39` describe the `.ts` check as always on. It needs an app for Source Code, and `.ts` must follow its category.
- `README.md:15`, `README.md:45`, `GuideSheet.swift:40` and the cask's notes say *every* file type goes back. Types another app changed since are left alone.
- `README.md:14` and `GuideSheet.swift:38` say "every change". FileRouter keeps the last 50 finished changes and 20 snapshots.
- `README.md:78` can be read as "don't use `brew uninstall`". Put the Homebrew part in its own sentence.
- `README.md:47`: the upgrade steps may need a second **Open Anyway**, because the app isn't notarized. Needs a Mac test.
- `docs/DESIGN.md` has no section for 1.3, and lines 397, 460 and 505 still describe `.ts` as excluded or warned about. `docs/MACOS-NOTES.md:84` still lists `.ts` routing as to do.
- `docs/DESIGN.md` section 15 and `docs/ROADMAP.md` are dated 29 December 2026, a day after this review.
- Users who had added `.ts` to another category by hand now have it in two categories. Mention it in the release notes, or move it automatically.

---

# Better code

These are not bugs. B1 to B5 are worth doing *with* the fixes, because each removes the cause of several findings.

| ID | Suggestion | Why |
|---|---|---|
| ✅ B1 | **One `releaseAll` in the engine, under one lock.** Finish or refuse unfinished records, release from the ownership list, remove leftover helper entries, restart once, compare with the settings on disk. Never touch the settings file. | Uninstall is now "apply an empty configuration, then put the file back". That detour causes C1, H2, H3, H4, M1 and M17. |
| ✅ B2 | **One function: "which types use the helper?"** Use it in the repair, the recheck, the notices and the uninstall. | Each asks its own version of the question; two forgot `.ts` (H5). |
| ✅ B3 | **One function: "where does the helper send this extension?"** | About five copies: `Status.swift:56-70`, `Router.swift:75-77`, `AppModel.swift:383-410`, `ApplyCommands.swift:28-37`, `Sheets.swift:150-153`. They already disagree (M7, L7). |
| ✅ B4 | **Undo Back as one combined change.** | Fixes M10 and M11, and makes the result readable. |
| ✅ B5 | **One `canStart(flow)` check** for busy, uninstalled, unfinished, broken settings, still loading, or another sheet open. | Each action checks a different subset (H7, M3, M5, M14, M15). |
| ✅ B6 | **Carry data inside the flow:** `.quickChoose(target)`, `.uninstallReview(plan, rows)`. | `quickTarget`, `uninstallPlan` and `uninstallRows` can disagree with the open sheet, which is why `QuickChooseSheet.swift:16` needs its workaround. |
| ✅ B7 | **One runner for long work.** | The same progress, `Task` and `catch` block is written six times in `AppModel+Apply.swift` (lines 23, 63, 96, 144, 215, 304). They already differ in when they reload. |
| ✅ B8 | **One protocol for FileRouter's errors.** | `friendly` lists the types by hand and missed one (M2). |
| ✅ B9 | **Merge `rowForUninstall` into `row(for:)`** (`AppModel+Apply.swift:194-207`, `AppModel.swift:746-763`). | Nearly the same code twice. |
| ✅ B10 | **Reuse `Engine.releasingAll`** in `AppModel.swift:515-517` and `WriteCommands.swift:34-37`. | The same three lines in three places. |
| ✅ B11 | **One label function for a type, and one check for "is this the helper?"** | Texts say both "No extension" and "Files without extension", and IDs are compared in several ways. |
| ✅ B12 | **Do less work while drawing.** Look up apps and icons once per file in `QuickChooseSheet.swift:22-26`; decode settings once per record in `RecordDetails`; read the settings file once in `ApplyCommands.swift:27`, not once per row; read the history off the main thread in `beginUndoBack`; look up the helper's fallback apps only when they are needed. | Avoids pauses with many apps or a long history. |
| ✅ B13 | **Remove unused code:** `RecordDetails.reversed` (`RecordDetails.swift:10`) and `FileHead.kind(of:)`. Nothing uses them. | Less to read. |
| ✅ B14 | **Small clean-ups:** write `guard !(!paths.isSystem && hooks.isLive)` (`Engine.swift:435`) as a named condition, move the comment at `HistorySheet.swift:67` to `HistoryRow`, and make the 15-second check limit adjustable in tests. | Clearer code and faster tests. |

**Leave as it is:** `State(initialValue:)` (needed without Xcode), applying only the plan the user approved, the two guards against the helper opening itself, the on-disk check before unregistering, `Catalog.smartRoutes` as plain data, and keeping the settings file by default.

---

# Notes for the fixes

Facts from reading the code that aren't in the findings. The designs are suggestions; the behaviour in each finding is what counts.

| For | Notes |
|---|---|
| C1, M13, B14 | The check is `Verification.ok` (`Engine.swift:60-64`). The waits are statics at `143-144`: `verifyTimeout` (15 s) and `helperRegistrationWait` (12 s). Make them adjustable first, so the new tests are fast. |
| ✅ B1 | `prepareUninstall` (`548-574`) now calls `apply(releasingAll(config))`, checks, unregisters the helper, then deletes the data or writes the settings file back. Suggested order for `releaseAll`, all under one lock: handle an unfinished record, build the release from `ownership.json`, add leftover helper entries, save "restart needed", write, restart once, compare the settings on disk, unregister, and delete the history last if asked. |
| B1, H5 | The uninstall tests in `TransactionTests.swift` and `movedAppReregistersHelperOnlyWhenInUse` use the current functions, so they will need updating. Keep what they protect. |
| H2 | `plan` (`265`) sets `before = inputs.appliedConfig ?? fileBytes`. `PlannedApply.configBefore` then feeds both the record and `writeAppliedConfig`. |
| H3 | Undo restarts only `if attempted \|\| record.needsRestart == true` (`780`) and never sets `needsRestart` itself. |
| H5 | `repairHelperIfMoved` (`428-441`) looks only at `noExtensionKey`, and so does `AppModel.recheckFilesWithoutExtension`. |
| H6 | The location check is `isLastingLocation` (`444-453`). |
| H7, M3, M4 | `quickChoose` and `confirmQuickChoose` edit the live `draft`. `closeFlow` only restores `draftBeforeReset`. |
| H8 | `Router.decideSmart` receives only `isVideo`, so it can't tell text from binary or unreadable. `resolve` always falls back to TextEdit. `Sniffer.isMPEGTransportStream` tries only offset 0 (188-byte packets) and 4 (192-byte). `HelperApp.systemApp(for:)` takes the first listed app. |
| M2 | `Engine.UninstallError` is the type `friendly` is missing. |
| M7 | `missingApps` (`235-242`) checks the helper, not the app it forwards to. |
| M8 | The task group is in `HelperApp.inspect`. |
| M9 | `ensureHelperRegistered` throws at `296`, which ends the whole apply. |
| M10, M11 | `undoBack` loops over `undoLocked`. Combine the records newest to oldest, so each type ends at the oldest undone state, and keep the conflict rules. |
| M12 | `StatusContext` compares with `saved`. |
| ✅ L12 | Conflicting types are skipped at `773-774`, but stay in the ownership list. |
| ✅ L13 | `complete` calls `writeAppliedConfig(record.configAfter)` (`355`), which deletes the file when the value is nil. |
| ✅ L15 | `SystemHooks.live.unregister` calls `waitUntilExit()` after `try? p.run()`. |
| Sandbox | Its resolver answers with the entry's app, or TextEdit if there is no entry. Its hooks don't record `unregister`, so add that for the uninstall tests. |

## Reproductions

✅ Turned into real tests (see [Tests to add](#tests-to-add)), and `docs/review-2-repro/` was deleted. The instructions below are kept for reference.

The 28 test programs from the review were in `docs/review-2-repro/`. They **print** what happens and pass either way, so they aren't regression tests. Turn them into tests with `#expect`. To run them, copy them into the test target, and don't leave them there:

```sh
cp docs/review-2-repro/*.swift Tests/FileRouterPlatformTests/
scripts/test.sh --filter Repro
rm Tests/FileRouterPlatformTests/Repro{,2,3}Tests.swift
```

They only use the sandbox, and don't touch real settings. They call today's functions, so B1 will stop some of them compiling.

| Finding | Test | Finding | Test |
|---|---|---|---|
| C1 | `r1`, `t2` | M6 | `r11` |
| H1 | `s3`, `s4`, `s5`, `t1` | M7 | `r7` |
| H2 | `s2` | M9 | `r8` |
| H3 | `r2` (uninstall), `s1` (undo) | M10 | `r5`, `s9` |
| H4 | `s6` | M12 | `r9` |
| H5 | `r3` | M13 | `r12` |
| H6 | `s7`, `s8` | M16 | `r4` |
| H8 | `r10` | L10 | `t3` |
| M1 | `r6` | L12 | `s10` |
| M2 | `s12` | L13 | `s11` |
| | | L18 | `s13` |

Two names mislead: `s13` lists the apps offered for some types, and `t3` shows that undos aren't listed in the history. M8 was reproduced with a separate script that wasn't kept. Findings marked Code have no reproduction.

---

# Tests to add

✅ All added: `Tests/FileRouterPlatformTests/ReviewTwoTests.swift` (uninstall, undo, moved app, `.ts` plans, exit codes, error texts), `Tests/FileRouterCoreTests/SmartRouteTests.swift` (`.ts` routing and detection), `Tests/FileRouterPlatformTests/DeadlineTests.swift` (slow reads) and `Tests/FileRouterCoreTests/ReviewTwoCoreTests.swift` (statuses after an upgrade, the Finder choice for `.ts`). The `prepare-uninstall` exit codes are tested through `Engine.uninstallVerdict`, which decides them. The command-line binary itself isn't run by the tests, because it always uses the real home folder.

The 110 existing tests passed, but these cases had none:

- **Uninstall:** already-default app, deleted original app, failure then retry, broken settings file, linked settings file, unfinished record, helper entry not in the list, uninstall then apply then undo.
- **Undo:** failed restart then retry. Undo Back with conflicts, a failure halfway, the number of restarts, and more than 20 changes.
- **Moved app:** only `.ts` uses the helper, a second copy, each temporary place, registration that has no effect.
- **`.ts`:** missing Video app, missing Source Code app, a stream cut mid-packet, binary, unreadable, slow reads.
- **Command line:** every exit code of `prepare-uninstall`, because the cask will depend on them.

# What was checked, and what wasn't

**How:** six reviewers read the code separately, and all six reported: engine, command line and cask; window and Finder; design; simpler code; helper and `.ts` routing; texts against behaviour. Their main claims were then tested in a separate copy: 28 small test programs in three rounds, all with temporary settings. They print what happens rather than pass or fail. See [Reproductions](#reproductions).

**Checked, no problem found**

- All 110 existing tests pass at this commit.
- The published `FileRouter-1.3.zip` matches the checksum in the cask.
- No other extension shares the macOS type of `.ts`, so routing it changes nothing else.
- The helper is recognised in upper and lower case in the places checked.
- Uninstall after a failed *first* apply works: the ownership list is rebuilt from the history. Only a later apply fails (H1).

**Not tested**

- The real window, the Finder service and VoiceOver.
- A real `brew install`, `upgrade` or `uninstall`. C2 comes from reading the cask and Homebrew's source.
- A real `lsd` restart, and moving or deleting the installed app.
- Whether Undo can restore a type to the helper after the helper was unregistered. Undo never registers it again (only apply does, `Engine.swift:296`), so this needs a Mac test.

**Still to check by hand after the fixes**

- Undo now registers the helper before it puts back a helper entry. Test this after a real uninstall and reinstall.
- The Finder service on a real Mac:
  - the `.ts` question and its default;
  - Cancel keeps the window's own edits;
  - several files selected;
  - starting it while FileRouter is closed;
  - starting it while a sheet is open, or while the settings file is broken.
- The bars in the window: "Use This Copy" (open `build/FileRouter.app` while the installed copy exists), "FileRouter was updated or reinstalled", and "Restore Choices".
- The uninstall sheet end to end, ideally on a test user account. This covers "Almost Done" when moving to the Trash fails, and quitting when the sheet closes.
- `brew uninstall` and `brew upgrade` with the stricter cask and a 1.4 build. Check that exit 1 really stops Homebrew before the app is deleted, and that Homebrew's quit no longer waits on the "discard changes?" question.
- `.ts` routing with real recordings, including one cut mid-packet, and with the Video app removed.
- The helper's read limit with a file on a slow network disk or in iCloud.
