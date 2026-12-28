# FileRouter roadmap

Next tasks, chosen by the owner on 29 Dec 2026. Done items get a ✅.

1. ✅ **Moved-app check.** If FileRouter is moved, re-register its helper automatically instead of only warning.
2. ✅ **Clean uninstall.** "Uninstall FileRouter…": release every managed type (conflict-safe), check nothing still points at the helper, unregister it, then move the app to the Trash. Safety rule 9.
3. ✅ **History window.** Every past apply and undo, newest first, with "Undo Back to Here" (reverses each newer change in turn) and the snapshot list.
4. ✅ **`.ts` routed by content.** `.ts` is both TypeScript and MPEG transport-stream video. Point it at the helper, which sends video (sync byte `0x47` every 188 bytes) to the Video app and everything else to the Source Code app.
5. ✅ **Finder Quick Action.** Right-click a file → "Always Open This Kind With…" opens a small panel to pick the app, review and apply, without the main window.
6. ✅ **Homebrew.** `brew install --cask jhnmks/tap/filerouter` from the tap repository [jhnmks/homebrew-tap](https://github.com/jhnmks/homebrew-tap). The cask source is also kept in `packaging/homebrew/Casks/filerouter.rb`; update `version` and `sha256` there and in the tap with each release. `brew uninstall` and `brew upgrade` run `filerouter prepare-uninstall --yes` first (the `uninstall script:` step, which runs outside Homebrew's sandbox), so file types go back before the app is deleted; after an upgrade the user re-applies with Review and Apply.
