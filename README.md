# FileRouter

**Choose which app opens each kind of file on your Mac, including files with no extension.**

FileRouter is a small macOS app. Pick an app for a whole category, such as Source Code → Zed, PDF → your reader or Video → IINA. Give single extensions their own app, review every change before it happens, and undo it anytime.

macOS won't let you choose an app for files like `LICENSE`, `Makefile` or `.zshrc` (type `public.data`). FileRouter handles them with a tiny built-in helper.

## Features

- **20 categories (191 extensions) in 5 sections:** Text & Code, Documents (PDF, Word, Spreadsheets, Presentations, E-books), Media (Images, Video, Audio, Camera RAW, Subtitles), Design (Fonts, 3D & Design), Archives & Installers.
- **Per-extension control:** follow the category, use its own app, or **Not Set** to leave it to macOS. You can also add extensions that aren't listed.
- **Extensions no app declares** (`.tf`, `.toml`, `.env`, `.zig`…) are set by extension.
- **Files without an extension** go to FileRouter Helper. It sends text files to your chosen app, shows binary files in Finder, then quits. It never runs in the background.
- **Review before apply:** every change shows the old app and the new app. Nothing changes until you click Apply.
- **Status at a glance:** what opens each category now, and a warning with a Fix button when another app has taken a type over.
- **Safe undo:** a snapshot before every change. Undo reverses only what FileRouter changed, and never overwrites changes made by other apps.
- **Never touched:** your web browser and web pages, apps, installers and disk images (shown read-only).
- **Command-line tool** inside the app, at `/Applications/FileRouter.app/Contents/Helpers/filerouter`: `status`, `plan`, `apply`, `undo`, `finish`, `why <file>`. Run it with `--help` for details.
- No login items, no background process, no network access, no data collection.

## Requirements

- macOS 26 or later (tested on macOS 27.2)
- Apple silicon (the v1.0 release build is arm64 only; build from source for Intel)

## Install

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
- Deleting the app doesn't undo its settings by itself. Before removing FileRouter, choose **⋯ › Stop Managing All Types…** and apply: every type FileRouter manages goes back to how it was before FileRouter (types other apps changed since are left alone). One **Undo** only reverses the last apply.
- `.ts` (TypeScript) isn't in any category, because macOS also uses it for MPEG video.

## Acknowledgements

Ideas (not code) from [OpenWithPanel](https://github.com/zhaojiannet/openwithpanel) (MIT) and the `duti`/`dutix` projects.

## License

[GNU Affero General Public License v3.0](LICENSE)
