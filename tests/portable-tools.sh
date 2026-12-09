#!/bin/bash
# Fail if a test calls a GNU-only tool without a fallback. Such a call gets
# rc=127 on macOS and can look like a refusal (rc != 0), so the test passes
# for the wrong reason. lib-timeout.sh is excluded because it owns the
# `timeout` call behind a command -v check; lines with `command -v` are
# excluded in every file.
#   ./tests/portable-tools.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
fail=0

scan() { # <pattern> <label>
  local pattern="$1" label="$2" f hit
  for f in "$root"/tests/*.sh; do
    [ "$f" = "$root/tests/lib-timeout.sh" ] && continue
    [ "$f" = "$root/tests/portable-tools.sh" ] && continue
    # compat-lint.sh contains the forbidden patterns as data, to scan lib/.
    [ "$f" = "$root/tests/compat-lint.sh" ] && continue
    # run-all.sh calls timeout behind a command -v check with a bash watchdog
    # fallback on the next lines; the guard is two lines above the call.
    [ "$f" = "$root/tests/run-all.sh" ] && continue
    # Skip comment lines: the word timeout in prose is not a call.
    hit=$(grep -nE "$pattern" "$f" 2>/dev/null | grep -v 'command -v' | grep -vE '^[0-9]+:[[:space:]]*#' || true)
    if [ -n "$hit" ]; then
      printf 'FAIL  %s in %s:\n%s\n' "$label" "$(basename "$f")" "$hit"
      fail=1
    fi
  done
}

scan '(^|[^A-Za-z_-])timeout[[:space:]]' 'bare timeout call (use msoa_timeout from lib-timeout.sh)'
scan '(^|[^A-Za-z_-])sha256sum([^A-Za-z_]|$)' 'GNU sha256sum'
scan 'stat[[:space:]]+-c' 'GNU stat -c'
scan 'readlink[[:space:]]+-[fe]' 'GNU readlink -f/-e'
scan 'grep[[:space:]]+(-[A-Za-z]*[[:space:]]+)*-P' 'GNU grep -P'
scan 'date[[:space:]]+-d[[:space:]]' 'GNU date -d'
scan 'xargs[[:space:]]+(-[A-Za-z]*[[:space:]]+)*-a[[:space:]]' 'GNU xargs -a'
scan 'mktemp[[:space:]].*--suffix' 'GNU mktemp --suffix'
# BSD sed needs an explicit backup suffix: sed -i '' . A quoted next token is
# the suffix form; anything else after -i is the GNU form.
scan "sed[[:space:]]+-i[[:space:]]+[^'\"]" "GNU sed -i (macOS needs: sed -i '')"

[ "$fail" = "0" ] || exit 1
printf 'portable-tools: clean\n'
