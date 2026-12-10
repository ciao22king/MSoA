#!/bin/bash
# msoa_tmpdir registers created dirs through a shared file so that
# msoa_cleanup_run removes them even though msoa_tmpdir runs in a subshell.
#   ./tests/tmp-cleanup.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-tmpcleanup.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }

export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
export MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1
export MSOAg_TMPLIST="$work/tmpl.$$"
for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done

d=$(msoa_tmpdir)
if [ -d "$d" ]; then good "tmpdir created"; else bad "tmpdir not created"; fi

# Real usage loses the in-memory registration because msoa_tmpdir runs in a
# subshell; simulate that here.
MSOAg_CLEANUP_PATHS=""

msoa_cleanup_run
if [ -d "$d" ]; then bad "tmpdir not removed by cleanup"; else good "tmpdir removed by cleanup"; fi
if [ -f "$MSOAg_TMPLIST" ]; then bad "tmpl file left behind"; else good "tmpl file removed"; fi

[ "$fail" = "0" ] || exit 1
printf 'tmp-cleanup: clean\n'
