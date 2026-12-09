#!/bin/bash
# Every catalogue key must match a line the code actually passes to the
# translator, byte for byte: msoa_translate_message looks the whole line up
# with awk '$1 == key'. Three keys missed their two leading spaces
# ("  no translations recorded yet" in 60-report.sh, "  no translated apps
# recorded yet." in 70-update.sh, "optimisation skipped (--no-optimize)" via
# msoa_note which adds the spaces itself ... no: msoa_note prints them, the
# lookup gets the bare line). The test drives the real lookup for each of the
# three call shapes and requires a translation back.
#   ./tests/i18n-keys.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
fail=0
lookup() { # <lang> <english line>
  awk -F'\t' -v key="$2" '$1 == key { print $2; found = 1 } END { exit found ? 0 : 1 }' "$root/data/i18n/$1.tsv" 2>/dev/null
}
check() { # <label> <line>
  local label="$1" line="$2" out_it out_ja
  out_it=$(lookup it "$line") || out_it=""
  out_ja=$(lookup ja "$line") || out_ja=""
  if [ -n "$out_it" ] && [ -n "$out_ja" ]; then
    printf 'PASS  %s\n' "$label"
  else
    printf 'FAIL  %s: it=[%s] ja=[%s] (no catalogue hit, stays English)\n' "$label" "$out_it" "$out_ja"
    fail=1
  fi
}
check "history: no translations recorded yet" "  no translations recorded yet"
check "update-all: no translated apps recorded yet." "  no translated apps recorded yet."
check "translate: optimisation skipped (--no-optimize)" "optimisation skipped (--no-optimize)"
[ "$fail" = "0" ] || exit 1
printf 'i18n-keys: clean\n'
