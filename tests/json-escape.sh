#!/bin/bash
# msoa_json_escape must escape newline, CR and control characters so the
# result stays a valid JSON string literal.
#   ./tests/json-escape.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-jsonesc.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }

export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
export MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1
for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done

# newline becomes \n
out=$(printf 'a\nb' | { read -r -d '' s; msoa_json_escape "$s"; })
# build input via variable to keep the newline
s=$'line1\nline2'
out=$(msoa_json_escape "$s")
if [ "$out" = 'line1\nline2' ]; then good "newline escaped"; else bad "got '$out'"; fi

# no raw control char in output
if [ "$(printf '%s' "$out" | tr -d '\n' | wc -c)" = "$(printf '%s' "$out" | wc -c)" ]; then good "no raw newline"; else bad "raw newline leaked"; fi

# tab
s=$'a\tb'
out=$(msoa_json_escape "$s")
if [ "$out" = 'a\tb' ]; then good "tab escaped"; else bad "got '$out'"; fi

# quote and backslash
s='a"b\c'
out=$(msoa_json_escape "$s")
if [ "$out" = 'a\"b\\c' ]; then good "quote and backslash escaped"; else bad "got '$out'"; fi

[ "$fail" = "0" ] || exit 1
printf 'json-escape: clean\n'
