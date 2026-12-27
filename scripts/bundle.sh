#!/bin/sh
# Builds build/FileRouter.app. It does not install; move it to /Applications yourself
# or run scripts/install.sh.
#   Contents/MacOS/FileRouter                      the window
#   Contents/Helpers/filerouter                    the CLI (also used to query LaunchServices from a fresh process)
#   Contents/Helpers/FileRouter Helper.app         opens files without an extension
# and signs everything ad hoc, inside out.
set -eu
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

swift build --build-system native -c "$CONFIG"
BIN="$(swift build --build-system native -c "$CONFIG" --show-bin-path)"

# The standalone helper from milestone 1 would leave a second registered copy of the same bundle ID.
OLD="build/FileRouter Helper.app"
if [ -d "$OLD" ]; then
  "$LSREG" -u "$OLD" 2>/dev/null || true
  rm -rf "$OLD"
fi

if [ ! -f Support/AppIcon.icns ]; then
  swift scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o Support/AppIcon.icns
fi

rm -rf build/app.noindex
APP="build/FileRouter.app"
HELPER="$APP/Contents/Helpers/FileRouter Helper.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$HELPER/Contents/MacOS"

cp Support/Info-Helper.plist "$HELPER/Contents/Info.plist"
cp "$BIN/FileRouterHelper" "$HELPER/Contents/MacOS/FileRouter Helper"
printf 'APPL????' > "$HELPER/Contents/PkgInfo"

cp "$BIN/filerouter" "$APP/Contents/Helpers/filerouter"

cp Support/Info-App.plist "$APP/Contents/Info.plist"
cp "$BIN/FileRouterApp" "$APP/Contents/MacOS/FileRouter"
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

plutil -lint "$APP/Contents/Info.plist" "$HELPER/Contents/Info.plist" >/dev/null

codesign --force --sign - "$HELPER"
codesign --force --sign - "$APP/Contents/Helpers/filerouter"
codesign --force --sign - "$APP"
codesign --verify --strict --deep "$APP"
echo "built $APP"
