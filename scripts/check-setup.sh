#!/usr/bin/env bash
set -u

case ${1:-} in
  '') require_pane=0 ;;
  --in-rex) require_pane=1 ;;
  *) printf 'Usage: %s [--in-rex]\n' "${0##*/}" >&2; exit 2 ;;
esac

errors=0
check() {
  if command -v "$1" >/dev/null 2>&1; then
    printf 'OK      %s\n' "$1"
  else
    printf 'MISSING %s\n' "$1" >&2
    errors=$((errors + 1))
  fi
}

if [[ $(uname -s) != Darwin ]]; then
  printf 'This Rat app build requires macOS.\n' >&2
  exit 1
fi
major=$(sw_vers -productVersion | cut -d . -f 1)
if [[ $major =~ ^[0-9]+$ && $major -ge 14 ]]; then
  printf 'OK      macOS %s\n' "$(sw_vers -productVersion)"
else
  printf 'MISSING macOS 14 or later\n' >&2
  errors=$((errors + 1))
fi
check swift
check codex
if [[ -n ${RAT_REX:-} && -x $RAT_REX ]]; then
  rex_cli=$RAT_REX
elif command -v rex >/dev/null 2>&1; then
  rex_cli=$(command -v rex)
else
  rex_cli=
  check rex
fi
if [[ -n $rex_cli && $require_pane -eq 1 ]]; then
  if [[ -n ${REX_BLOCK:-} ]] && "$rex_cli" whoami --json >/dev/null 2>&1; then
    printf 'OK      connected Rex pane\n'
  else
    printf 'MISSING live Rex pane: run this inside the affected pane\n' >&2
    errors=$((errors + 1))
  fi
fi
printf 'Compare installed tool versions to the README. Hook trust is checked in Codex, not here.\n'
[[ $errors -eq 0 ]]
