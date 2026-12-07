#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname)" == Darwin ]] || { echo 'Rat.app builds on macOS.' >&2; exit 1; }
rex_bin="$(command -v rex)"
: "${TMPDIR:=$HOME/.cache/rat/tmp}"
mkdir -p "$TMPDIR"
export TMPDIR
swift build -c release
bin="$(swift build -c release --show-bin-path)"
mkdir -p dist/Rat.app/Contents/{MacOS,Resources}
install -m 755 "$bin/Rat" dist/Rat.app/Contents/MacOS/Rat
printf '%s\n' "$rex_bin" > dist/Rat.app/Contents/Resources/rex-path.txt
install -m 644 scripts/Info.plist dist/Rat.app/Contents/Info.plist
install -m 644 scripts/embedded/{pane.py,pane.html} dist/Rat.app/Contents/Resources/
codesign --force --sign - dist/Rat.app
printf '%s\n' "$PWD/dist/Rat.app"
