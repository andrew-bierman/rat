#!/usr/bin/env bash
set -euo pipefail

usage() {
  printf 'Usage: %s [--with-acp] [--pane-config FILE] [--open]\n' "${0##*/}"
}

launch=0
build_options=()
pane_config=
while [[ $# -gt 0 ]]; do
  case $1 in
    --pane-config)
      if [[ $# -lt 2 || $2 != /* ]]; then usage >&2; exit 2; fi
      pane_config=$2
      build_options=(--with-acp)
      shift
      ;;
    --open) launch=1 ;;
    --with-acp) build_options=(--with-acp) ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
  shift
done

cd -P "$(dirname "$0")/.."
./scripts/check-setup.sh "${build_options[@]+${build_options[@]}}"
./scripts/build-app.sh "${build_options[@]+${build_options[@]}}"

if [[ -n $pane_config ]]; then
  ./scripts/rat-pane --config "$pane_config" doctor
fi

if [[ $launch -eq 1 ]]; then
  open "$PWD/dist/Rat.app"
fi
