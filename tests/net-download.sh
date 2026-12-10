#!/bin/bash
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-netdownload.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }
export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
export MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1
export MSOAg_TMPLIST="$work/tmpl.$$"
for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done
mkdir -p "$work/bin" "$work/http"
printf 'hello' > "$work/http/f.txt"
# fake curl that writes an empty body and exits 0 (truncated)
cat > "$work/bin/curl" <<'SH'
#!/bin/bash
out=""
while [ $# -gt 0 ]; do
  case "$1" in -o) shift; out="$1" ;; esac
  shift
done
: > "$out"
exit 0
SH
chmod +x "$work/bin/curl"
PATH="$work/bin:$PATH" MSOA_TEST_HTTP="$work/http" MSOA_TEST_LOG="$work/log" \
  msoa_net_get "http://x/f.txt" "$work/out.txt" >/dev/null 2>&1
rc=$?
if [ "$rc" -ne 0 ]; then good "empty download rejected"; else bad "empty download accepted"; fi
if [ ! -e "$work/out.txt" ]; then good "no partial file left"; else bad "partial file left"; fi
# normal download via stubs/curl works
cp "$root/tests/stubs/curl" "$work/bin/curl"
PATH="$work/bin:$PATH" MSOA_TEST_HTTP="$work/http" MSOA_TEST_LOG="$work/log" \
  msoa_net_get "http://x/f.txt" "$work/out2.txt" >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 0 ] && [ "$(cat "$work/out2.txt")" = "hello" ]; then good "good download accepted"; else bad "good download rejected"; fi
[ "$fail" = "0" ] || exit 1
printf 'net-download: clean\n'
