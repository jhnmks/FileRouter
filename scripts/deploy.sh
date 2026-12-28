#!/bin/sh
# Test, build, install to /Applications, and relaunch FileRouter.
# The build copy stays in build/FileRouter.app. Nothing is installed if a test fails.
set -eu
cd "$(dirname "$0")/.."
scripts/test.sh
scripts/bundle.sh "$@"
scripts/install.sh
open /Applications/FileRouter.app
