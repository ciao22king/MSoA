#!/bin/bash
# setup.sh/install.sh must refuse a prefix that names the filesystem root or
# an empty value: with PREFIX=/ the uninstall path becomes /share/msoa and
# /bin/msoa, and with --prefix= the space form dies but the = form silently
# falls back to a default the user did not ask for.
#
#   ./tests/setup-prefix.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-prefix.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
export HOME="$work/home"
mkdir -p "$HOME"
fail=0
check() { if [ "$1" = "1" ]; then printf 'PASS  %s\n' "$2"; else printf 'FAIL  %s\n' "$2"; fail=1; fi; }

out=$(bash "$root/setup.sh" --prefix= --uninstall --force 2>&1); rc=$?
[ "$rc" != "0" ] && case "$out" in *"needs a directory"*) ok=1 ;; *) ok=0 ;; esac || ok=0
check "$ok" "setup --prefix= (empty) is refused like --prefix with no value (rc=$rc: $out)"

out=$(bash "$root/setup.sh" --prefix=/ --uninstall --force 2>&1); rc=$?
[ "$rc" != "0" ] && case "$out" in *"Nothing installed under ."* | *"Nothing installed under /share"*) ok=0 ;; *) ok=1 ;; esac || ok=0
check "$ok" "setup --prefix=/ is refused, not turned into an empty prefix (rc=$rc: $out)"

out=$(bash "$root/setup.sh" --prefix=/tmp --uninstall --force 2>&1); rc=$?
case "$out" in *"Nothing installed under /tmp"*) ok=1 ;; *) ok=0 ;; esac
check "$ok" "setup --prefix=/tmp still works (rc=$rc)"
[ "$rc" = "0" ] || fail=1

out=$(bash "$root/install.sh" --prefix= 2>&1); rc=$?
case "$out" in *"needs a directory"*) ok=1 ;; *) ok=0 ;; esac
check "$ok" "install --prefix= (empty) is refused (rc=$rc: $out)"
[ "$fail" = "0" ] || exit 1
printf 'setup-prefix: clean\n'
