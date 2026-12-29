# FileRouter roadmap

Next tasks, chosen by the owner on 28 Dec 2026. Done items get a ✅.

1. ✅ **Moved-app check.** If FileRouter is moved, re-register its helper automatically instead of only warning.
2. ✅ **Clean uninstall.** "Uninstall FileRouter…": release every managed type (conflict-safe), check nothing still points at the helper, unregister it, then move the app to the Trash. Safety rule 9.
3. ✅ **History window.** The last 50 finished changes, newest first, with "Undo Back to Here" (reverses that change and every newer one as one combined change) and the last 20 snapshots. An undo is not a row of its own: the change it undid stays in the list, crossed out.
4. ✅ **`.ts` routed by content.** `.ts` is both TypeScript and MPEG transport-stream video. When Source Code has an app, point `.ts` at the helper, which sends video (sync byte `0x47` every 188 or 192 bytes) to the Video app and TypeScript to the Source Code app. In 1.4, content that is neither follows "Files that aren't text".
5. ✅ **Finder Quick Action.** Right-click a file → "Always Open This Kind With…" opens FileRouter's main window with a small sheet to pick the app, review and apply just that change. For `.ts` it asks which files are meant (1.4).
6. ✅ **Homebrew.** `brew install --cask jhnmks/tap/filerouter` from the tap repository [jhnmks/homebrew-tap](https://github.com/jhnmks/homebrew-tap). The cask source is also kept in `packaging/homebrew/Casks/filerouter.rb`; update `version` and `sha256` there and in the tap with each release. `brew uninstall` and `brew upgrade` run `filerouter prepare-uninstall --yes` first (the `uninstall script:` step, which runs outside Homebrew's sandbox), so file types go back before the app is deleted; after an upgrade the user re-applies with Review and Apply. From 1.4 the step uses `must_succeed: true`, so Homebrew stops if a type would still open with FileRouter Helper. Publish that cask only together with the 1.4 release.
