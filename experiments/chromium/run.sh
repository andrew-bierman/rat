#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 3 ]]; then
  echo "Usage: run.sh <Rat executable> <Rex session ID> <Codex pane ID>" >&2
  exit 2
fi
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export RAT_PANE_ASSETS="$here/dist"
exec "${RAT_PYTHON:-python3}" "$here/../../scripts/embedded/pane.py" "$1" "$here/launch-pixel.sh" "$2" "$3"
