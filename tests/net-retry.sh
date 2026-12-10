#!/bin/bash
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-netretry.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }
export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
export MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1
export MSOAg_TMPLIST="$work/tmpl"
for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done
mkdir -p "$work/bin" "$work/http"
printf 'hello' > "$work/http/f.txt"
export work
cat > "$work/bin/curl" <<'SH'
#!/bin/bash
counter="$work/counter"
n=$(cat "$counter" 2>/dev/null || echo 0)
n=$((n+1))
echo "$n" > "$counter"
out=""
while [ $# -gt 0 ]; do
  case "$1" in -o) shift; out="$1" ;; esac
  shift
done
if [ "$n" = "1" ]; then
  [ -n "$out" ] && : > "$out"
  printf '503 0.001\n'
  exit 0
fi
cp "$work/http/f.txt" "$out"
printf '200 0.001\n'
exit 0
SH
chmod +x "$work/bin/curl"
export PATH="$work/bin:$PATH"
export MSOA_NET_RETRIES=1
rm -f "$work/counter"
msoa_net_get "http://x/f.txt" "$work/out.txt" >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 0 ]; then good "download succeeds after retry"; else bad "download failed (rc=$rc)"; fi
if [ "$(cat "$work/counter")" = "2" ]; then good "attempt count is 2"; else bad "attempt count is $(cat "$work/counter")"; fi
if [ "$(cat "$work/out.txt")" = "hello" ]; then good "content correct"; else bad "content wrong"; fi
[ "$fail" = "0" ] || exit 1
printf 'net-retry: clean\n'