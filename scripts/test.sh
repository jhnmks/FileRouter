#!/bin/sh
# Swift Testing ships with Command Line Tools but is not on the default search path.
set -eu
cd "$(dirname "$0")/.."
FW=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
exec swift test --build-system native \
  -Xswiftc -F -Xswiftc "$FW" \
  -Xlinker -rpath -Xlinker "$FW" "$@"
