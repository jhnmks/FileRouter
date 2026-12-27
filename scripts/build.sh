#!/bin/sh
# Command Line Tools only (no Xcode): the default Swift Build backend fails to start,
# so use the native build system.
set -eu
cd "$(dirname "$0")/.."
exec swift build --build-system native "$@"
