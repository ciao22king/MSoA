#!/bin/bash
# msoa apps lists the catalogue.
#   ./tests/apps.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-apps.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }

export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
export MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1

# (i) number of lines without --json is 153
n=$(MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data" \
    MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1 \
    "$root/bin/msoa" apps 2>/dev/null | wc -l)
if [ "$n" = "153" ]; then good "text output has 153 lines"; else bad "got $n lines"; fi

# (ii) --json valid JSON with 153 elements
json=$(MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data" \
    MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1 \
    "$root/bin/msoa" apps --json 2>/dev/null)
if printf '%s\n' "$json" | python3 -m json.tool >/dev/null 2>&1; then good "json is valid"; else bad "invalid json"; fi
cnt=$(printf '%s\n' "$json" | python3 -c "import json,sys; print(len(json.load(sys.stdin)))")
if [ "$cnt" = "153" ]; then good "json has 153 elements"; else bad "json has $cnt elements"; fi

# (iii) --query photoshop returns >=1 line, --query zzzz returns 0
q1=$(MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data" \
    MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1 \
    "$root/bin/msoa" apps --query photoshop 2>/dev/null | wc -l)
if [ "$q1" -ge 1 ]; then good "query photoshop returns $q1 line(s)"; else bad "query photoshop returns 0"; fi

q2=$(MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data" \
    MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1 \
    "$root/bin/msoa" apps --query zzzz 2>/dev/null | wc -l)
if [ "$q2" = "0" ]; then good "query zzzz returns 0"; else bad "query zzzz returns $q2"; fi

# (iv) --query without value returns 2
MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data" \
    MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1 \
    "$root/bin/msoa" apps --query >/dev/null 2>&1
rc=$?
if [ "$rc" = "2" ]; then good "--query without value returns 2"; else bad "got rc=$rc"; fi

# --help returns 0
MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data" \
    MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1 \
    "$root/bin/msoa" apps --help >/dev/null 2>&1
rc=$?
if [ "$rc" = "0" ]; then good "--help returns 0"; else bad "--help rc=$rc"; fi

[ "$fail" = "0" ] || exit 1
printf 'apps: clean\n'
