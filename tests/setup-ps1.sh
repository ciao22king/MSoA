#!/bin/bash
# setup.ps1 must not pipe install.ps1 into Out-Null: that swallows the exit
# code, so a failed install reported success.
#   ./tests/setup-ps1.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
file="$root/setup.ps1"
fail=0
check() { if [ "$1" = "1" ]; then printf 'PASS  %s\n' "$2"; else printf 'FAIL  %s\n' "$2"; fail=1; fi; }

if grep -q '& \$installer @arguments 2>&1 | Out-Null' "$file"; then bad=0; else bad=1; fi
check "$bad" "install.ps1 is not piped to Out-Null"

if grep -q '> \$null 2>&1' "$file"; then has=1; else has=0; fi
check "$has" "install.ps1 output is redirected to \$null"

# Functional check when pwsh is available.
if ! command -v pwsh >/dev/null 2>&1 && [ ! -x /tmp/pwsh/pwsh ]; then
  printf 'SKIP  no pwsh available\n'
  [ "$fail" = "0" ] || exit 1
  printf 'setup-ps1: clean\n'
  exit 0
fi
PWSH=$(command -v pwsh 2>/dev/null || echo /tmp/pwsh/pwsh)

# A failing install.ps1 must make setup.ps1 exit non-zero.
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-setup-ps1.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin"
cat > "$work/install.ps1" <<'PS1'
param([string]$Prefix = '', [switch]$Silent)
exit 7
PS1
# Run setup.ps1 pointing at our failing install.ps1 via a local copy.
cp "$file" "$work/setup.ps1"
"$PWSH" -ExecutionPolicy Bypass -File "$work/setup.ps1" -Silent 2>&1 | head -5
rc=${PIPESTATUS[0]}
# pwsh may not propagate; check $LASTEXITCODE via a wrapper instead.
cat > "$work/run.ps1" <<PS1
& '$work/setup.ps1' -Silent
exit \$LASTEXITCODE
PS1
"$PWSH" -ExecutionPolicy Bypass -File "$work/run.ps1" >/dev/null 2>&1
rc=$?
if [ "$rc" -ne 0 ]; then good=1; else good=0; fi
check "$good" "setup.ps1 exits non-zero when install.ps1 fails"

[ "$fail" = "0" ] || exit 1
printf 'setup-ps1: clean\n'
