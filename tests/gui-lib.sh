#!/bin/bash
# GUI library parsers: pure functions in gui/src/lib, exercised with node.
#   ./tests/gui-lib.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
command -v node >/dev/null 2>&1 || { printf 'SKIP  gui-lib needs node\n'; exit 0; }
node --experimental-strip-types "$root/tests/gui-lib.mjs" "$root"
