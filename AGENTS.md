# FileRouter: notes for coding agents

Read `docs/MACOS-NOTES.md` (what we learned about macOS, and the safety rules) and `docs/DESIGN.md` (what we built) first.

## Build and test (Command Line Tools only, no Xcode)

- Test: `scripts/test.sh`
- Build: `scripts/build.sh` (debug, `.build/`)
- App bundle: `scripts/bundle.sh` builds `build/FileRouter.app`
- **After every change to the app, run `scripts/deploy.sh`.** It bundles, installs to `/Applications/FileRouter.app` and relaunches. The owner wants the installed copy updated every time; don't ask first.
- Keep the build output at `build/FileRouter.app`. Don't move it or hide it.

## Safety

- Installing only copies the app. Never apply file-type changes (`filerouter apply`, `selftest`, `undo`, `restore`) on the owner's Mac without asking first.
- Follow the safety rules in `docs/MACOS-NOTES.md` section 4.
