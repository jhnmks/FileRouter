#!/bin/sh
# Copies build/FileRouter.app to /Applications and registers it. Run only when you want to install.
# The helper's location is what LaunchServices remembers, so keep the app in one place.
set -eu
cd "$(dirname "$0")/.."

LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
SRC="build/FileRouter.app"
DEST="/Applications/FileRouter.app"

[ -d "$SRC" ] || { echo "run scripts/bundle.sh first" >&2; exit 1; }
[ -w /Applications ] || { echo "/Applications is not writable for this user" >&2; exit 1; }

pkill -x FileRouter 2>/dev/null || true

# Earlier installs went to ~/Applications; remove that copy so only one is registered.
OLD="$HOME/Applications/FileRouter.app"
if [ -d "$OLD" ]; then
  "$LSREG" -u "$OLD/Contents/Helpers/FileRouter Helper.app" 2>/dev/null || true
  "$LSREG" -u "$OLD" 2>/dev/null || true
  rm -rf "$OLD"
fi

rm -rf "$DEST"
cp -R "$SRC" "$DEST"

# Only the installed copy should be known to LaunchServices.
"$LSREG" -u "$SRC/Contents/Helpers/FileRouter Helper.app" 2>/dev/null || true
"$LSREG" -u "$SRC" 2>/dev/null || true
"$LSREG" -f "$DEST"
# Register the embedded helper explicitly and give LaunchServices a moment, so the window
# doesn't open while files without an extension briefly resolve to TextEdit.
"$LSREG" -f "$DEST/Contents/Helpers/FileRouter Helper.app"
sleep 2
echo "installed $DEST"
