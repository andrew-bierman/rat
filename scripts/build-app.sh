#!/usr/bin/env bash
set -euo pipefail
cd -P "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin ]] || { echo 'Rat.app builds on macOS.' >&2; exit 1; }

app="$PWD/dist/Rat.app"
local_state="$PWD/.build/rat-local"
for path in .build dist "$app" "$app/Contents" \
  "$app/Contents/"{MacOS,Resources,_CodeSignature,Info.plist} "$app/Contents/MacOS/Rat" \
  "$local_state" "$local_state/"{tmp,cache,config,security,modules}; do
  if [[ -L $path ]]; then
    printf 'Build output must stay in the checkout. Symlink found at %s\n' "$path" >&2
    exit 1
  fi
done

# Keep SwiftPM's writable directories beside the checkout's other build artifacts.
mkdir -p "$local_state/"{tmp,modules}
export TMPDIR="$local_state/tmp"
export CLANG_MODULE_CACHE_PATH="$local_state/modules"
export SWIFTPM_MODULECACHE_OVERRIDE="$local_state/modules"
build_args=(-c release --cache-path "$local_state/cache"
  --config-path "$local_state/config" --security-path "$local_state/security")
swift build "${build_args[@]}"
bin="$(swift build "${build_args[@]}" --show-bin-path)"

mkdir -p "$app/Contents/"{MacOS,Resources}
install -m 755 "$bin/Rat" "$app/Contents/MacOS/Rat"
if [[ -f "$app/Contents/Resources/rex-path.txt" ]]; then
  unlink "$app/Contents/Resources/rex-path.txt"
fi
install -m 644 scripts/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf '%s\n' "$app"
