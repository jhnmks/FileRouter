#!/bin/sh
# Creates the helper test files (docs/MACOS-NOTES.md section 5). Usage: scripts/make-test-files.sh [dir]
set -eu
D="${1:-/tmp/filerouter-tests}"
MARK=".filerouter-test-files"
# Only ever delete a folder this script created (it leaves a marker file).
if [ -e "$D" ]; then
  if [ -f "$D/$MARK" ]; then
    chmod -R u+rwX "$D" 2>/dev/null || true
    rm -rf "$D"
  else
    echo "$D already exists and wasn't made by this script; choose another folder." >&2
    exit 1
  fi
fi
mkdir -p "$D/batch"
: > "$D/$MARK"
cd "$D"

printf 'export PATH="$HOME/bin:$PATH"\nalias ll="ls -la"\n' > .zshrc
printf 'MIT License\n\nCopyright (c) 2026\n' > LICENSE
printf 'all:\n\tswift build\n' > Makefile
: > empty

# Greek UTF-8 longer than 8 KB; the 8192-byte cut lands inside a 2-byte letter.
{ printf 'x'; yes 'α' | head -n 5000 | tr -d '\n'; printf '\n'; } > greek-long

printf 'hello from UTF-16\n' | iconv -f UTF-8 -t UTF-16 > utf16
printf '\312\341\353\347\354\335\361\341\r\n' > legacy-greek-1253

printf 'spaces\n' > 'name with spaces'
printf 'quotes\n' > "it's \"quoted\""
printf 'greek name\n' > 'σημειώσεις'

printf '\211PNG\r\n\032\n\000\000\000\rIHDR\000\000\000\001' > png-noext

printf '#!/bin/sh\necho hi\n' > exec-noext
chmod +x exec-noext

printf 'secret\n' > noread
chmod 000 noread

i=1
while [ "$i" -le 10 ]; do printf 'batch file %s\n' "$i" > "batch/file$i"; i=$((i + 1)); done

echo "$D"
