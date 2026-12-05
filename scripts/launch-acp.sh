#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 2 || $1 != -- ]]; then
  printf 'Usage: %s -- /absolute/path/to/trusted-agent [args...]\n' "${0##*/}" >&2
  exit 2
fi
shift
if [[ $1 != /* || ! -f $1 || ! -x $1 ]]; then
  printf 'Choose a trusted ACP executable by its absolute path.\n' >&2
  exit 2
fi

# Keep the caller's project directory when the script lives in another checkout.
export RAT_ACP_CWD
RAT_ACP_CWD="$(pwd -P)"
checkout="$(cd -P "$(dirname "$0")/.." && pwd -P)"
app="$checkout/dist/Rat.app"
export RAT_OWNER_BINARY="$app/Contents/MacOS/rat-rex-owner"
if [[ ! -f $RAT_OWNER_BINARY || ! -x $RAT_OWNER_BINARY ]]; then
  printf 'Missing packaged owner. Run ./scripts/setup.sh --with-acp in the Rat checkout.\n' >&2
  exit 1
fi

/usr/bin/codesign --verify --strict "$RAT_OWNER_BINARY"
/usr/bin/codesign --verify --deep --strict "$app"
if [[ -z ${RAT_REX:-} ]]; then
  rex_cli="$(command -v rex)" || rex_cli=
  if [[ $rex_cli == /* && -x $rex_cli ]]; then
    export RAT_REX="$rex_cli"
  fi
fi
export RAT_ACP_COMMAND
RAT_ACP_COMMAND="$(/usr/bin/osascript -l JavaScript -e 'function run(argv) { return JSON.stringify(argv); }' -- "$@")"
exec "$app/Contents/MacOS/Rat"
