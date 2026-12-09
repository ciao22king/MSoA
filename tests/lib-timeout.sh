#!/bin/bash
# Portable per-command timeout for the test suite. GNU timeout is not on
# macOS, so a test that calls it directly gets rc=127 and can pass for the
# wrong reason ("refused, rc=127").
#
#   msoa_timeout <seconds> <command...>
#
# Returns the command exit code, or 124 when the watchdog had to kill it.
# Set MSOA_TEST_NO_TIMEOUT=1 to force the watchdog branch (used in CI
# verification on hosts that do have GNU timeout).
# Works with bash 3.2: no associative arrays, no wait -n, no mapfile.

msoa_timeout() {
  local sec="$1"
  shift
  if [ -z "${MSOA_TEST_NO_TIMEOUT:-}" ] && command -v timeout >/dev/null 2>&1; then
    timeout -k 2 "$sec" "$@"
    return $?
  fi
  "$@" &
  local pid=$!
  local watchdog
  (
    sleep "$sec"
    kill -TERM "$pid" 2>/dev/null
    sleep 1
    kill -KILL "$pid" 2>/dev/null
  ) &
  watchdog=$!
  wait "$pid" 2>/dev/null
  local rc=$?
  kill "$watchdog" 2>/dev/null
  wait "$watchdog" 2>/dev/null
  if [ "$rc" = "143" ] || [ "$rc" = "137" ]; then
    # Terminated by the watchdog before it finished.
    if ! kill -0 "$pid" 2>/dev/null; then
      return 124
    fi
  fi
  return "$rc"
}
