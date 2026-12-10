#!/bin/bash
# msoa_find_app_dir must pick the shallowest bundle, not the one with the
# shortest path: a top-level app whose name is long must win over a deeply
# nested helper whose path happens to be shorter.
#   ./tests/find-app-dir.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-findapp.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }

export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
export MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1
for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done

mkdir -p "$work/a/b/c/d"
mkdir -p "$work/This-Is-A-Long-Top-Level-Application-Name.app"
mkdir -p "$work/a/b/c/d/deep.app"

got=$(msoa_find_app_dir "$work")
want="$work/This-Is-A-Long-Top-Level-Application-Name.app"
if [ "$got" = "$want" ]; then good "shallowest app chosen"; else bad "got '$got' want '$want'"; fi

[ "$fail" = "0" ] || exit 1
printf 'find-app-dir: clean\n'
