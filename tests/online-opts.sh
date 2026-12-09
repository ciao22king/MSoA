#!/bin/bash
# The online option parser must refuse a missing value for --timeout, like every
# other value parser in lib/msoa. Before the fix, "--timeout" at the end of the
# command line became an empty timeout (rc=0, default silently used), and
# "--timeout --json" swallowed --json as the timeout value, so a mistyped
# command line did something different from what the user asked.
#   ./tests/online-opts.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
msoa_die() { printf 'DIE: %s\n' "$*" >&2; exit 1; }
. "$root/lib/msoa/05-net.sh"
eval "$(awk '/^msoa_cmd_online\(\)/,/^}/' "$root/lib/msoa/80-online.sh")"

msoa_repo_slug() { printf 'ciao22king/MSoA\n'; }
msoa_tmpdir() { printf '/tmp/msoa-online-test\n'; }
msoa_net_offline() { return 0; }
msoa_describe_host() { printf 'TestHost\n'; }
msoa_net_user_agent() { printf 'msoa/test\n'; }
msoa_net_timeout() { printf '%s\n' "${MSOA_NET_TIMEOUT:-unset}"; }
msoa_net_retries() { printf '2\n'; }
msoa_net_mirror_mode() { printf 'auto\n'; }
msoa_net_token() { printf ''; }
msoa_json_escape() { printf '%s' "$1"; }
msoa_online_json() { printf '[]\n'; }
msoa_heading() { :; }
msoa_field() { :; }
msoa_say() { :; }
msoa_note() { :; }
msoa_ok() { :; }
msoa_warn() { :; }
msoa_err() { :; }
msoa_installed_apps() { printf ''; }
# Non-json path helpers (only --json is exercised below).
msoa_online_probe() { return 0; }

mkdir -p /tmp/msoa-online-test

fail=0
check_rc() { # <label> <want-rc> <args...>
  local label="$1" want="$2"; shift 2
  ( msoa_cmd_online "$@" ) >/dev/null 2>&1
  local got=$?
  if [ "$got" = "127" ]; then
    printf 'FAIL  %s: tool missing, not a refusal (rc=127)\n' "$label"; fail=1
  elif [ "$got" = "$want" ]; then
    printf 'PASS  %s (rc=%s)\n' "$label" "$got"
  else
    printf 'FAIL  %s: got rc=%s want rc=%s\n' "$label" "$got" "$want"
    fail=1
  fi
}
check_rc "--timeout with no value at end is refused" 1 --json --timeout
check_rc "--timeout with its value still works" 0 --json --timeout 5
check_rc "--timeout= with an empty value is refused" 1 --json --timeout=
check_rc "--timeout=5 still works" 0 --json --timeout=5

# The value actually reaches the report, not just the exit code.
out=$(msoa_cmd_online --json --timeout 7 2>/dev/null)
case "$out" in
  *'"timeout": 7'*) printf 'PASS  --timeout 7 is reported as 7\n' ;;
  *) printf 'FAIL  --timeout 7 reported: %s\n' "$out"; fail=1 ;;
esac

[ "$fail" = "0" ] || exit 1
printf 'online-opts: clean\n'
