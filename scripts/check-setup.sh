#!/usr/bin/env bash
set -u

require_pane=0
legacy_codex=0
with_acp=0
for option in "$@"; do
  case $option in
    --in-rex) require_pane=1 ;;
    --with-acp) with_acp=1 ;;
    --legacy-codex) legacy_codex=1 ;;
    *) printf 'Usage: %s [--in-rex] [--legacy-codex] [--with-acp]\n' "${0##*/}" >&2; exit 2 ;;
  esac
done

errors=0
missing() {
  printf 'MISSING %s\n' "$1" >&2
  errors=$((errors + 1))
}

if [[ $(uname -s) != Darwin ]]; then
  printf 'This Rat app build requires macOS.\n' >&2
  exit 1
fi
mac_version=$(sw_vers -productVersion)
major=${mac_version%%.*}
if [[ $major =~ ^[0-9]+$ && $major -ge 14 ]]; then
  printf 'OK      macOS %s\n' "$mac_version"
else
  missing 'macOS 14 or later'
fi

if ! xcode-select -p >/dev/null 2>&1; then
  missing 'selected Apple developer tools (Xcode or Command Line Tools)'
elif swift_version=$(swift --version 2>/dev/null) &&
  [[ $swift_version =~ Swift[[:space:]]version[[:space:]]([0-9]+)\.([0-9]+) ]] &&
  (( BASH_REMATCH[1] > 5 || (BASH_REMATCH[1] == 5 && BASH_REMATCH[2] >= 9) )); then
  printf 'OK      Swift %s.%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
else
  missing 'working Swift 5.9 or later'
fi

if [[ $with_acp -eq 1 ]]; then
  export RUSTUP_AUTO_INSTALL=0
  if cargo_version=$(cargo --version 2>/dev/null) &&
    rust_version=$(rustc --version 2>/dev/null) &&
    [[ $rust_version =~ ^rustc[[:space:]]([0-9]+)\.([0-9]+) ]] &&
    (( BASH_REMATCH[1] > 1 || (BASH_REMATCH[1] == 1 && BASH_REMATCH[2] >= 89) )); then
    printf 'OK      %s and %s\n' "$cargo_version" "$rust_version"
  else
    missing 'working Cargo and Rust 1.89 or later for --with-acp'
  fi
fi

if [[ $legacy_codex -eq 1 ]]; then
  if codex_version=$(codex --version 2>/dev/null) &&
    [[ $codex_version =~ ^codex-cli[[:space:]]([0-9]+)\.([0-9]+)\.([0-9]+) ]] &&
    (( BASH_REMATCH[1] > 0 || BASH_REMATCH[2] >= 166 )); then
    printf 'OK      %s\n' "$codex_version"
  else
    missing 'Codex CLI 0.166 or later'
  fi
fi

if [[ -n ${RAT_REX:-} ]]; then
  rex_cli=$RAT_REX
else
  rex_cli=$(command -v rex) || rex_cli=
fi
if [[ $rex_cli != /* || ! -f $rex_cli || ! -x $rex_cli ]] ||
  ! "$rex_cli" whoami --help >/dev/null 2>&1; then
  missing 'Rex CLI with whoami (set RAT_REX to its absolute executable path if needed)'
elif [[ $require_pane -eq 1 ]]; then
  if [[ -n ${REX_BLOCK:-} ]] && "$rex_cli" whoami --json >/dev/null 2>&1; then
    printf 'OK      connected Rex pane\n'
  else
    missing 'live Rex pane: run this inside the affected pane'
  fi
else
  printf 'OK      Rex CLI\n'
fi

[[ $errors -eq 0 ]]
