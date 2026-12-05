#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 || ${1##*/} != Rat.app ]]; then
  printf 'Usage: %s /path/to/Rat.app\n' "${0##*/}" >&2
  exit 2
fi
[[ "$(uname -s)" == Darwin ]] || { echo 'This archive requires macOS.' >&2; exit 1; }
app="$(cd -P "$(dirname "$1")" && pwd)/Rat.app"
owner="$app/Contents/MacOS/rat-rex-owner"

signature_report() {
  local bundle=$1 nested="$1/Contents/MacOS/rat-rex-owner"
  local target signature
  /usr/bin/codesign --verify --deep --strict "$bundle"
  /usr/bin/codesign --verify --strict "$nested"
  for target in "$bundle" "$nested"; do
    signature="$(/usr/bin/codesign --display --verbose=4 "$target" 2>&1)"
    if ! /usr/bin/grep -qx 'Signature=adhoc' <<< "$signature"; then
      printf 'Expected an ad-hoc signature on %s.\n' "$target" >&2
      return 1
    fi
    printf '%s\n' "$signature"
  done
}

if [[ -L $app || -L $owner || ! -x $owner ]]; then
  printf 'Expected a local ACP bundle. Build with ./scripts/setup.sh --with-acp.\n' >&2
  exit 1
fi
signature_report "$app" >/dev/null
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")"
arch="$(/usr/bin/lipo -archs "$app/Contents/MacOS/Rat")"
owner_arch="$(/usr/bin/lipo -archs "$owner")"
if [[ ! $version =~ ^[0-9]+(\.[0-9]+)*$ || $arch != "$owner_arch" || ( $arch != arm64 && $arch != x86_64 ) ]]; then
  printf 'Expected a numeric bundle version and matching arm64 or x86_64 executables.\n' >&2
  exit 1
fi

output="$(mktemp -d "${app%/*}/rat-local-archive.XXXXXX")"
complete=0
cleanup() {
  if [[ $complete -eq 0 ]]; then
    rm -R -- "$output"
  fi
}
trap cleanup EXIT
archive="Rat-$version-macOS-$arch-adhoc.zip"
cd "$output"
/usr/bin/ditto -c -k --keepParent "$app" "$archive"
/usr/bin/shasum -a 256 "$archive" > "$archive.sha256"
/usr/bin/shasum -a 256 -c "$archive.sha256"
/usr/bin/ditto -x -k "$archive" extracted
{
  printf 'Archive: %s\nVersion: %s\nArchitecture: %s\n' "$archive" "$version" "$arch"
  printf 'Strict verification of extracted app and owner:\n'
  signature_report extracted/Rat.app
} > signature-report.txt
rm -R -- extracted
complete=1
printf '%s\n' "$output"
