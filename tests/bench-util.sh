#!/bin/bash
# msoa_bench_utility must not crash on zero or non-numeric timings.
#   ./tests/bench-util.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-benchutil.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }

export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
export MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test
for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done

# time 0
out=$(msoa_bench_utility 100 50 0 10 speed 2>"$work/err")
rc=$?
if [ "$rc" = "0" ]; then good "time 0 returns 0"; else bad "time 0 rc=$rc"; fi
if [ -s "$work/err" ]; then bad "time 0 wrote stderr: $(cat "$work/err")"; else good "time 0 no stderr"; fi
case "$out" in *[0-9]*) good "time 0 result is a number ($out)";; *) bad "time 0 result not a number: $out";; esac

# non-numeric
out=$(msoa_bench_utility abc def ghi jkl speed 2>"$work/err2")
rc=$?
if [ "$rc" = "0" ]; then good "non-numeric returns 0"; else bad "non-numeric rc=$rc"; fi
if [ -s "$work/err2" ]; then bad "non-numeric wrote stderr"; else good "non-numeric no stderr"; fi
case "$out" in *[0-9]*) good "non-numeric result is a number ($out)";; *) bad "non-numeric result not a number: $out";; esac

[ "$fail" = "0" ] || exit 1
printf 'bench-util: clean\n'
