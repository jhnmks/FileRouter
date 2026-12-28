#!/bin/sh
# Builds build/FileRouter.app. It does not install; move it to /Applications yourself
# or run scripts/install.sh.
#   Contents/MacOS/FileRouter                      the window
#   Contents/Helpers/filerouter                    the CLI (also used to query LaunchServices from a fresh process)
#   Contents/Helpers/FileRouter Helper.app         opens files without an extension
# and signs everything ad hoc, inside out.
#
# The new bundle is assembled under a temporary name and only replaces build/FileRouter.app once
# it's complete and signed, so a failed build never leaves you without the last good one.
set -eu
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"

swift build --build-system native -c "$CONFIG"
BIN="$(swift build --build-system native -c "$CONFIG" --show-bin-path)"

if [ ! -f Support/AppIcon.icns ]; then
  swift scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o Support/AppIcon.icns
fi

APP="build/FileRouter.app"
NEW="build/.FileRouter.app.new"
HELPER="$NEW/Contents/Helpers/FileRouter Helper.app"
rm -rf "$NEW"
mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources" "$HELPER/Contents/MacOS"

cp Support/Info-Helper.plist "$HELPER/Contents/Info.plist"
cp "$BIN/FileRouterHelper" "$HELPER/Contents/MacOS/FileRouter Helper"
printf 'APPL????' > "$HELPER/Contents/PkgInfo"

cp "$BIN/filerouter" "$NEW/Contents/Helpers/filerouter"

cp Support/Info-App.plist "$NEW/Contents/Info.plist"
cp "$BIN/FileRouterApp" "$NEW/Contents/MacOS/FileRouter"
cp Support/AppIcon.icns "$NEW/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$NEW/Contents/PkgInfo"

plutil -lint "$NEW/Contents/Info.plist" "$HELPER/Contents/Info.plist" >/dev/null

codesign --force --sign - "$HELPER"
codesign --force --sign - "$NEW/Contents/Helpers/filerouter"
codesign --force --sign - "$NEW"
codesign --verify --strict --deep "$NEW"

rm -rf "$APP"
mv "$NEW" "$APP"
echo "built $APP"
