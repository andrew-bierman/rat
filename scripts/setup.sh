#!/usr/bin/env bash
set -euo pipefail

usage() {
  printf 'Usage: %s [--with-acp] [--open]\n' "${0##*/}"
}

launch=0
build_options=()
for option in "$@"; do
  case $option in
    --open) launch=1 ;;
    --with-acp) build_options=(--with-acp) ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

cd -P "$(dirname "$0")/.."
./scripts/check-setup.sh "${build_options[@]+${build_options[@]}}"
./scripts/build-app.sh "${build_options[@]+${build_options[@]}}"

if [[ $launch -eq 1 ]]; then
  open "$PWD/dist/Rat.app"
fi
