# FileRouter 1.4

## Safer uninstall and upgrade

- **Uninstalling no longer touches your settings file.** FileRouter puts your file types back straight from its own list, so your choices can't get lost, and a settings file with a mistake in it can't block uninstalling.
- **It works the first time.** FileRouter 1.3 could refuse to uninstall although everything had gone back. That happened when the app you chose was also macOS's own choice, or when the app you used before FileRouter had been deleted.
- **Homebrew stops when it has to.** If a file type would still open with FileRouter Helper, `brew uninstall` and `brew upgrade` now stop before deleting the app, and tell you what to do. In every other case they go ahead as before.
- **After `brew upgrade`**, FileRouter shows a bar: "FileRouter was updated or reinstalled". Click **Review and Apply** to set your file types again. Your choices are kept.
- An apply or undo that didn't finish is now finished before uninstalling, and blocks new changes until you finish or undo it.

## If FileRouter 1.3 cleared your choices

FileRouter 1.3 emptied the settings file while uninstalling and wrote it back only if everything went well. If its uninstall stopped, your choices stayed empty. FileRouter 1.4 notices this and shows **Restore Choices**. This puts your old choices back into the settings file without changing any file type; then click Review and Apply.

Stop Managing All Types leaves the same trace, so you'll see the bar after using it too. Click **Keep Cleared** if you meant it.

## .ts files

- Video recordings that start in the middle of a packet (often cut from a broadcast) are now recognised as video.
- Video never opens in a text editor. If your Video app is missing, it goes to the app that opened .ts before FileRouter, then to macOS's movie app, then FileRouter shows the file in Finder.
- A .ts file that is neither TypeScript nor video follows your "Files that aren't text" setting.
- If you added .ts to another category by hand before 1.3, it's now in two categories. Since 1.3 it belongs to Source Code. FileRouter points this out in the window, and you can remove it from the other category.

## Other improvements

- **Undo Back to Here** is one change: one snapshot, one restart of macOS's file-type service, one row per file type.
- **Opening a second copy of FileRouter** (for example a download) no longer takes over the helper. FileRouter asks first.
- **"Always Open This Kind With…" in Finder** asks which .ts files you mean: TypeScript, video, or all of them. Cancelling it no longer leaves the choice behind, and it offers **Other…** to pick any app.
- **If FileRouter Helper can't be set up**, everything else is still applied.
- Clearer messages and history titles.

SHA-256 of FileRouter-1.4.zip: `3d13918e8579af21549152532f59c1dd04bb9065423309c972ef737eefef76da`
