#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export NODE_ENV=production
export RAT_CHROMIUM_URL="$1"
exec node "$here/node_modules/@zenbu-labs/pixel/dist/bin.js" "$here/main.cjs"
