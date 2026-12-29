# FileRouter

**Choose which app opens each kind of file on your Mac, including files with no extension.**

FileRouter is a small macOS app. Pick an app for a whole category, such as Source Code → Zed, PDF → your reader or Video → IINA. Give single extensions their own app, review every change before it happens, and undo it anytime.

macOS won't let you choose an app for files like `LICENSE`, `Makefile` or `.zshrc` (type `public.data`). FileRouter handles them with a tiny built-in helper.

## Features

- **20 categories (191 extensions) in 5 sections:** Text & Code, Documents (PDF, Word, Spreadsheets, Presentations, E-books), Media (Images, Video, Audio, Camera RAW, Subtitles), Design (Fonts, 3D & Design), Archives & Installers.
- **`.ts` done right:** `.ts` is both TypeScript and MPEG video. Once you choose an app for Source Code (and `.ts` follows that category, with no app of its own and not Not Set), FileRouter Helper checks each `.ts` file: video goes to your Video app, TypeScript to your Source Code app.
- **From Finder:** right-click a file › **Services › Always Open This Kind With…**. FileRouter's window opens with a small sheet where you pick the app and review just that change. For `.ts` it asks whether you mean TypeScript files, video files or every `.ts` file.
- **History:** the last 50 changes FileRouter finished and the last 20 snapshots, with **Undo Back to Here**.
- **Clean uninstall:** **More › Uninstall FileRouter…** puts the file types FileRouter manages back to how they were before FileRouter, then the app moves itself to the Trash. Types another app changed since are left alone.
- **Per-extension control:** follow the category, use its own app, or **Not Set** to leave it to macOS. You can also add extensions that aren't listed.
- **Extensions no app declares** (`.tf`, `.toml`, `.env`, `.zig`…) are set by extension.
- **Files without an extension** go to FileRouter Helper. It sends text files to your chosen app, shows binary files in Finder, then quits. It never runs in the background.
- **Review before apply:** every change shows the old app and the new app. Nothing changes until you click Apply.
- **Status at a glance:** what opens each category now, and a warning with a Fix button when another app has taken a type over.
- **Safe undo:** a snapshot before every change. Undo reverses only what FileRouter changed, and never overwrites changes made by other apps.
- **Never touched:** your web browser and web pages, apps, installers and disk images (shown read-only).
- **Command-line tool** inside the app, at `/Applications/FileRouter.app/Contents/Helpers/filerouter`: `status`, `plan`, `apply`, `undo`, `finish`, `why <file>`, `prepare-uninstall`. Run it with `--help` for details.
- No login items, no background process, no network access, no data collection.

## Requirements

- macOS 26 or later (tested on macOS 27.2)
- Apple silicon (the v1.0 release build is arm64 only; build from source for Intel)

## Install

**With Homebrew:**

```sh
brew tap jhnmks/tap
brew trust jhnmks/tap        # Homebrew 7 asks before loading third-party casks
brew install --cask filerouter
```

Then open FileRouter once and allow it (see step 3 below).

| | What happens |
|---|---|
| `brew uninstall --cask filerouter` | First puts the file types FileRouter manages back to how they were before FileRouter (types another app changed since are left alone), then removes the app. Your choices stay in `~/.config/filerouter`. If a type would still open with FileRouter Helper, Homebrew stops and FileRouter stays installed; the message says what to do. |
| `brew uninstall --zap --cask filerouter` | The same, and also deletes your choices, FileRouter's history and its preferences. |
| `brew upgrade --cask filerouter` | **Also puts your file types back first**, because Homebrew can't tell an upgrade from an uninstall. Your choices are kept: after upgrading, open FileRouter and click **Review and Apply** in the "FileRouter was updated or reinstalled" bar to set them again. Because the app isn't notarized, macOS may ask you to allow the new version once more (**Open Anyway**, see step 3 below). |

**By hand:**

1. Download the latest `FileRouter-<version>.zip` from [Releases](../../releases) and unzip it.
2. Move `FileRouter.app` to `/Applications`. Keep it there, because macOS remembers where the helper is.
3. The app is signed ad hoc and **not notarized**, so macOS blocks it the first time. Open it once, click **Done**, then go to **System Settings › Privacy & Security** and click **Open Anyway** next to FileRouter. You don't need to turn off any security setting.

## How it works

macOS stores default apps in the LaunchServices preferences (`com.apple.LaunchServices/com.apple.launchservices.secure`, key `LSHandlers`). For most types FileRouter writes those entries directly and restarts `lsd` once. That avoids one confirmation dialog per type, and FileRouter's own review screen replaces them. For `public.data` it points the type at FileRouter Helper, because the public API refuses that type (error -50).

This format is **not documented by Apple** and may change with a macOS update. If a declared type doesn't take effect, FileRouter can ask macOS to set it through the official API, which then asks you to confirm.

Your choices are saved in `~/.config/filerouter/config.json`, which you can keep with your dotfiles. Snapshots and the undo journal live in `~/Library/Application Support/FileRouter/`.

More detail: [`docs/DESIGN.md`](docs/DESIGN.md) and [`docs/MACOS-NOTES.md`](docs/MACOS-NOTES.md).

## Build from source

Works with the Xcode Command Line Tools alone; full Xcode isn't needed.

```sh
scripts/test.sh      # unit tests
scripts/bundle.sh    # builds build/FileRouter.app
scripts/install.sh   # copies it to /Applications
```

## Known limitations

- Finder may keep showing a file's old icon until you log out, even though it already opens in the new app.
- Remove FileRouter with **More › Uninstall FileRouter…**, not by dragging it to the Trash. Uninstall puts the file types FileRouter manages back first; dragging the app away leaves the settings in place, and files without an extension stop opening.
- If you installed it with Homebrew, `brew uninstall --cask filerouter` is fine too: it does the same clean-up before deleting the app. If you uninstalled from the window, also run `brew uninstall --cask filerouter` so Homebrew stops listing it.

## Acknowledgements

Ideas (not code) from [OpenWithPanel](https://github.com/zhaojiannet/openwithpanel) (MIT) and the `duti`/`dutix` projects.

## License

[GNU Affero General Public License v3.0](LICENSE)
