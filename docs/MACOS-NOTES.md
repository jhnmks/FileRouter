# macOS notes: what we learned about default apps

The findings behind FileRouter, the traps to avoid and the safety rules every change must follow. Kept from the original project handoff (December 2026). What was built is in `docs/DESIGN.md`.

Labels:

- **[Tested]**: seen on the owner's Mac (macOS 27.2)
- **[Reported]**: from public docs, issues or other projects; not checked by us

---

## 1. The main problem

- **[Tested]** Most files with no extension (`LICENSE`, `Makefile`, `.zshrc`) have the type `public.data`.
- **[Tested]** `duti -s dev.zed.Zed public.data all` fails with error -50. A helper app that *declares* `public.data` gets the same -50; declaring the type is not enough.
- **[Tested]** Writing the entry straight into the LaunchServices preferences and restarting `lsd` works.
- **[Tested]** Writing through `CFPreferences` with the domain `com.apple.LaunchServices/com.apple.launchservices.secure` works and takes effect about 0.1 s after the `lsd` restart (milestone 0, see `docs/DESIGN.md` §11).
- **[Reported]** Zed declares text types but not `public.data`: https://github.com/zed-industries/zed/issues/63958

## 2. Three kinds of file type

| Kind | Example | Normal API | What works |
|---|---|---|---|
| Declared by an app | `.css`, `.yaml` | Works; macOS 26.4+ asks "Use" or "Keep" each time | Normal API, or direct write |
| Declared by no app (`dyn.*`) | `.nomad`, `.zig` | Error -50 | Entry keyed by extension (`LSHandlerContentTag`) |
| `public.data` | `LICENSE` | Error -50 | Content-type entry that points to the helper |

- **[Reported]** The normal API can return before the user answers its dialog. Reading the value back at once can give a false "failed".
- **[Tested]** Earlier `dutix` 0.5.3 runs failed with NSCocoaErrorDomain 256 on `public.markdown`, `com.adobe.psjs`, two Kotlin types and `org.gradle.source`. Cause unknown.

## 3. Traps

- **One extension can have several types.** `.ts` is TypeScript *and* MPEG video. Setting it moved `.ts` videos from IINA to Zed. **[Tested]**
- **One type can have several extensions.** `.cpp`, `.cc` and `.cxx` are all `public.c-plus-plus-source`. An app may claim only some of them (Zed claims `.cpp`), so check every extension, not the first. **[Tested]**
- **`.gitignore` has no extension.** The extension `gitignore` only matches `foo.gitignore`. The real file needs the `public.data` route.
- **Executables are separate.** A file with no extension and the executable bit is `public.unix-executable`. Leave it alone, so command-line programs keep opening in the terminal. **[Tested]**
- **Unknown extensions can fall back to `public.data`**, so the helper may receive binary files.
- **`public.html` is tied to the default browser.** Never touch it.
- **Defaults can be taken over** when another app, often Xcode, is installed or updated. **[Reported]**
- **`lsd` reads handler preferences only when it starts**, so a restart is needed. **[Reported]**
- **`lsd` saves app registrations about 10 s after a change.** Register the helper, wait at least 12 s, then restart. **[Reported]**
- **Restart `lsd` once per batch.** Repeated restarts get slow and cause false failures. **[Reported]**
- **Read the preferences file from disk.** `lsd` writes it directly, so the `cfprefsd` cache can be stale; writing back a stale copy can erase new entries. **[Reported]** by OpenWithPanel; not seen on the owner's Mac.
- **Finder caches file icons.** After a change the file opens in the new app, but its icon may stay old until logout. **[Tested]**
- **The preference format is not documented by Apple** and may change in any macOS update.
- **"Which app opens it now" can't decide whether putting a type back worked.** After an entry is removed or restored, macOS picks the app itself: another one if the original app was deleted, or the same app if that is macOS's own default. Decide success from the settings on disk (nothing may still name FileRouter Helper) and show the app only as a note. For an app the user just chose, the check still applies.
- **macOS can know the helper in several copies of FileRouter** (a second download, a copy in Downloads, a disk image). Registering one copy takes the helper away from the other. Don't take it over just by being opened; ask, and after registering check that macOS really uses this copy. Copies in temporary places (`/tmp`, `/var/tmp`, `/var/folders`, the Trash, App Translocation, read-only disk images) must never be registered.
- **Foundation drops `/private` when it resolves links**, so `/private/var/folders/…` comes back as `/var/folders/…` (and `/private/tmp` as `/tmp`). Compare paths with and without `/private`.
- **`lsregister` can fail to start.** Check that the process started before waiting for it; calling `waitUntilExit()` on a process that never ran can crash.

## 4. Safety rules

Every change FileRouter makes must follow these.

1. **Never write without a snapshot** that has been read back successfully.
2. **Never delete the whole preferences domain.** That also resets the browser, mail app and everything else.
3. **Never run a file.** The helper only passes it to an editor or shows it in Finder.
4. **Never open a file with "the default app"** from the helper. The default is the helper, so it would loop. Always name the app.
5. **Never pick the helper as its own editor.**
6. **Pass paths as URLs**, not through a shell command.
7. **Be open about the dialogs.** A direct write skips the macOS "Use / Keep" question, so FileRouter's own review and Apply button replace it.
8. **Do not tell users to turn off Gatekeeper** or other security settings. ("Open Anyway" for a single app is fine.)
9. **Undo before uninstall.** Restore `public.data` (and `.ts`) before the helper is removed. Uninstall works from the ownership list, never from the settings file, and fails if anything on disk still names the helper.

## 5. Test files for the helper

`scripts/make-test-files.sh` creates these in `/tmp/filerouter-tests`.

| File | Expected |
|---|---|
| `.zshrc`, `LICENSE`, `Makefile` | Editor |
| Empty file, no extension | Editor |
| Greek UTF-8 text, longer than 8 KB | Editor |
| UTF-16 text, Windows-1253 Greek | Editor |
| Name with spaces, quotes or Greek letters | Editor |
| PNG renamed with no extension | Shown in Finder |
| Executable with no extension | Terminal; the helper is not used |
| File without read permission | Clear error, no crash |
| 10 files opened together | All open once |
| Editor uninstalled | TextEdit |
| File on an external or network drive | Editor (not tested yet) |

Also worth testing: undo after a restart, moving the app to another folder, and a macOS update.

**`.ts` files** (when Source Code has an app):

| File | Expected |
|---|---|
| TypeScript `.ts` | Source Code app |
| MPEG-TS video `.ts`, also one cut mid-packet | Video app, then the app that opened `.ts` before FileRouter, then macOS's movie app, then Finder; never a text editor |
| `.ts` that is neither text nor video, or unreadable | Follows "Files that aren't text" |
| `.ts` on a slow network disk or in iCloud | Decided within about 3 s |

**Swift lesson:** a task group waits for all its children before it returns, so racing a blocking file read against a timer inside a task group can't enforce a timeout. The helper's 3-second read limit (`Deadline` in `FileRouterPlatform`) runs the read and a timer on dispatch queues and takes whichever finishes first; a read that hangs is simply left behind.

## 6. Ideas not built yet

- Rules by name (`Dockerfile` → Zed, `LICENSE` → TextEdit), by folder, or by first line (`#!/usr/bin/env python3`).
- ✅ Fix `.ts` properly: route it through the helper, TypeScript to the editor and video to the player. MPEG-TS files have the byte `0x47` every 188 bytes (192 for `.m2ts`-style packets), but a recording can start mid-packet, so look for the sync byte at any of the first 188/192 positions; text that is mostly printable ASCII is never video. Done in 1.3, made sturdier in 1.4 (`docs/DESIGN.md` §16).
- Hold Option while opening to choose an app once.
- "Why did this open here?": drop a file to see its type, its default app and which rule matched (`filerouter why` covers part of this).

## 7. Open questions

- Does the setting survive a macOS update?
- Does moving `FileRouter.app` break the link to the helper?
- Why did the Kotlin and Gradle types fail with error 256 under `dutix`?
- Does `LSHandlerPreferredVersions` matter? The tested form includes it; OpenWithPanel leaves it out.

## 8. Useful commands

```zsh
# File type
mdls -name kMDItemContentType -name kMDItemContentTypeTree FILE

# Current handlers
defaults read com.apple.LaunchServices/com.apple.launchservices.secure LSHandlers

# Bundle ID of an app
osascript -e 'id of app "Zed"'

# Register an app
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f PATH_TO_APP
```

## 9. Sources

- OpenWithPanel (MIT; ideas only, no code copied): https://github.com/zhaojiannet/openwithpanel
- Zed issue about `public.data`: https://github.com/zed-industries/zed/issues/63958
- Zed's declared types: https://raw.githubusercontent.com/zed-industries/zed/main/crates/zed/resources/info/DocumentTypes.plist
- Extension entries: https://github.com/jackchuka/macos-apphandlers-bridge/pull/15
- Batching and dialogs: https://github.com/jackchuka/macos-apphandlers-bridge/pull/17
- `lsd` timing: https://github.com/FearlessLang/Reconciliator/pull/10
- macOS 26.4 dialogs: https://scriptingosx.com/2026/03/macos-26-4-brings-more-default-app-confirmation-prompts/
- `dutix`: https://github.com/jackchuka/dutix
