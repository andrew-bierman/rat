#!/usr/bin/env bash
set -euo pipefail

if [[ $# -gt 1 ]]; then
  printf 'Usage: %s [--open]\n' "${0##*/}" >&2
  exit 2
fi
case ${1-} in
  '') launch=0 ;;
  --open) launch=1 ;;
  --help|-h) printf 'Usage: %s [--open]\n' "${0##*/}"; exit 0 ;;
  *) printf 'Usage: %s [--open]\n' "${0##*/}" >&2; exit 2 ;;
esac

cd -P "$(dirname "$0")/.."
./scripts/check-setup.sh
./scripts/build-app.sh

if [[ $launch -eq 1 ]]; then
  open "$PWD/dist/Rat.app"
fi
