#!/bin/bash
# Catalogue parsing must skip blanks/comments, keep empty fields aligned, and
# return 1 for an id that is not in the catalogue.
#   ./tests/profiles-parse.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-profiles-parse.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }

export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$work/data"
export MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1
mkdir -p "$work/data"
printf 'bundle_id\tname\tclass\tblockers\tstrategy\tnote\n# a comment line\n\ncom.a.app\tAppA\tclass-a\t\tkext-required\tstrat-a\tnote-a\ncom.b.app\tAppB\tclass-b\tblock-b\tstrat-b\t\n' > "$work/data/translate-profiles.tsv"
for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done

if msoa_profile_row "com.a.app" >/dev/null 2>&1; then good "present id resolves"; else bad "present id not found"; fi

if msoa_profile_row "com.missing" >/dev/null 2>&1; then bad "missing id resolved"; else good "missing id returns 1"; fi

fields=$(msoa_profile_fields "com.a.app")
cls=$(printf '%s' "$fields" | cut -d'|' -f1)
blk=$(printf '%s' "$fields" | cut -d'|' -f2)
strat=$(printf '%s' "$fields" | cut -d'|' -f3)
if [ "$cls" = "class-a" ] && [ -z "$blk" ] && [ "$strat" = "kext-required" ]; then good "empty field stays aligned"; else bad "got cls='$cls' blk='$blk' strat='$strat'"; fi

fields=$(msoa_profile_fields "com.b.app")
cls=$(printf '%s' "$fields" | cut -d'|' -f1)
blk=$(printf '%s' "$fields" | cut -d'|' -f2)
note=$(printf '%s' "$fields" | cut -d'|' -f4)
if [ "$cls" = "class-b" ] && [ "$blk" = "block-b" ] && [ -z "$note" ]; then good "trailing empty field parsed"; else bad "got cls='$cls' blk='$blk' note='$note'"; fi

fields=$(msoa_profile_fields "com.missing")
if [ "$fields" = "|||" ]; then good "unknown id gives empty fields"; else bad "got '$fields'"; fi

[ "$fail" = "0" ] || exit 1
printf 'profiles-parse: clean\n'