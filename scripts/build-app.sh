#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname)" == Darwin ]] || { echo 'Rat.app builds on macOS.' >&2; exit 1; }
: "${TMPDIR:=$HOME/.cache/rat/tmp}"
mkdir -p "$TMPDIR"
export TMPDIR
swift build -c release
bin="$(swift build -c release --show-bin-path)"
mkdir -p dist/Rat.app/Contents/{MacOS,Resources}
install -m 755 "$bin/Rat" dist/Rat.app/Contents/MacOS/Rat
if [[ -f dist/Rat.app/Contents/Resources/rex-path.txt ]]; then
  unlink dist/Rat.app/Contents/Resources/rex-path.txt
fi
install -m 644 scripts/Info.plist dist/Rat.app/Contents/Info.plist
codesign --force --sign - dist/Rat.app
printf '%s\n' "$PWD/dist/Rat.app"
