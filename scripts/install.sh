#!/bin/sh
# Copies build/FileRouter.app to /Applications and registers it. Run only when you want to install.
# The helper's location is what LaunchServices remembers, so keep the app in one place.
#
# Safe by construction:
#  - refuses while FileRouter is applying or undoing (it holds the write lock)
#  - copies to a temporary name first and swaps, so a failed copy never leaves you without an app
set -eu
cd "$(dirname "$0")/.."

LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
SRC="build/FileRouter.app"
DEST="/Applications/FileRouter.app"
NEW="/Applications/.FileRouter.app.new"
OLDCOPY="/Applications/.FileRouter.app.old"
LOCK="$HOME/Library/Application Support/FileRouter/lock"

[ -d "$SRC" ] || { echo "run scripts/bundle.sh first" >&2; exit 1; }
[ -w /Applications ] || { echo "/Applications is not writable for this user" >&2; exit 1; }
codesign --verify --strict --deep "$SRC"

# Copy first; nothing installed is touched yet.
rm -rf "$NEW" "$OLDCOPY"
cp -R "$SRC" "$NEW"
codesign --verify --strict --deep "$NEW"

# While FileRouter holds its write lock it's in the middle of a change: don't quit it.
mkdir -p "$(dirname "$LOCK")"
if ! /usr/bin/lockf -s -t 0 "$LOCK" true; then
  rm -rf "$NEW"
  echo "FileRouter is applying or undoing a change right now. Try again in a few seconds." >&2
  exit 1
fi
if pgrep -x FileRouter >/dev/null 2>&1; then
  osascript -e 'tell application id "local.filerouter-app" to quit' >/dev/null 2>&1 || true
fi
i=0
while pgrep -x FileRouter >/dev/null 2>&1 && [ "$i" -lt 20 ]; do sleep 0.25; i=$((i + 1)); done
if pgrep -x FileRouter >/dev/null 2>&1; then
  rm -rf "$NEW"
  echo "FileRouter didn't quit (it may be busy). Quit it and try again." >&2
  exit 1
fi

# Swap: the old app stays until the new one is in place.
[ -d "$DEST" ] && mv "$DEST" "$OLDCOPY"
mv "$NEW" "$DEST"
rm -rf "$OLDCOPY"

# Only the installed copy should be known to LaunchServices.
"$LSREG" -u "$SRC/Contents/Helpers/FileRouter Helper.app" 2>/dev/null || true
"$LSREG" -u "$SRC" 2>/dev/null || true
"$LSREG" -f "$DEST"
"$LSREG" -f "$DEST/Contents/Helpers/FileRouter Helper.app"
# lsd saves registrations about 10 seconds later. Wait the full time, so nothing restarts lsd
# before the helper's registration is saved (docs/MACOS-NOTES.md).
echo "waiting 12 seconds for macOS to save the registration..."
sleep 12
echo "installed $DEST"
