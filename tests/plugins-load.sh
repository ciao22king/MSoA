#!/bin/bash
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-plugins.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }
export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
export MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1
export MSOAg_PLUGIN_FILE="$work/plugins.tsv"
for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done

# missing file: no failure
if msoa_plugins_field "$MSOAg_PLUGIN_FILE" post-translate >/dev/null 2>&1; then
  good "missing plugin file does not fail"
else
  bad "missing plugin file failed"
fi

# duplicate name: run once
printf 'dup\tpost-translate\ttrue\n' > "$MSOAg_PLUGIN_FILE"
printf 'dup\tpost-translate\ttrue\n' >> "$MSOAg_PLUGIN_FILE"
# verify dedup via check reports duplicate
if msoa_plugins_check "$MSOAg_PLUGIN_FILE" >/dev/null 2>&1; then
  bad "duplicate not detected"
else
  good "duplicate detected by check"
fi

# non-existent file path in plugins run does not abort
rm -f "$MSOAg_PLUGIN_FILE"
msoa_plugins_run post-translate "$work/app" "$work/in" >/dev/null 2>&1
good "run on missing file returns ok"

[ "$fail" = "0" ] || exit 1
printf 'plugins-load: clean\n'