#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname)" == Darwin ]] || { echo 'Packaged-hook smoke runs on macOS.' >&2; exit 1; }
: "${TMPDIR:=$HOME/.cache/rat/tmp}"
mkdir -p "$TMPDIR"
export TMPDIR

# Exercise the real packaging path, then check the bundle it produced.
app="$(scripts/build-app.sh | tail -n 1)"
exe="$app/Contents/MacOS/Rat"
[[ -x "$exe" ]] || { echo "Missing executable: $exe" >&2; exit 1; }
for key in CFBundleShortVersionString CFBundleVersion; do
  packaged="$(/usr/libexec/PlistBuddy -c "Print $key" "$app/Contents/Info.plist")"
  source="$(/usr/libexec/PlistBuddy -c "Print $key" scripts/Info.plist)"
  [[ "$packaged" == "$source" ]] || { echo "Bundle $key $packaged does not match scripts/Info.plist $source" >&2; exit 1; }
done

# Disk-backed fixture state home; the hook must stay observational on malformed input.
state_home="$(mktemp -d "$TMPDIR/rat-hook-smoke.XXXXXX")"
trap 'rm -rf "$state_home"' EXIT
set +e
printf '{}' | env -u REX_SERVER -u REX_HOST -u REX_SESSION -u REX_BLOCK \
  RAT_STATE_HOME="$state_home" RAT_REX=/usr/bin/false "$exe" bind-codex
status=$?
set -e
[[ $status -eq 0 ]] || { echo "bind-codex exited $status; the hook must never fail an agent turn" >&2; exit 1; }
if [[ -n "$(find "$state_home" -mindepth 1 -print -quit)" ]]; then
  echo 'bind-codex wrote state into RAT_STATE_HOME on malformed input' >&2
  exit 1
fi
echo "Packaged hook smoke passed: bind-codex swallowed malformed input and recorded no binding."
