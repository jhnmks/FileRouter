#!/bin/sh
# Build, install to /Applications, and relaunch FileRouter.
# The build copy stays in build/FileRouter.app.
set -eu
cd "$(dirname "$0")/.."
scripts/bundle.sh "$@"
scripts/install.sh
open /Applications/FileRouter.app
