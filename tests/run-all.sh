#!/bin/bash
# Run every shell test in tests/ and print one final table.
#
#   ./tests/run-all.sh [--list] [--only <name>] [--timeout <sec>]
#
# Tests are found with a glob, so a new tests/*.sh file is covered with no
# change here. Each test runs with `bash <file>` under a timeout. The matrix
# in tests/ci-matrix.txt says on which system a test can run; a test that the
# current system cannot run is printed as SKIP with the reason from that
# file. The exit code is 1 when a test fails or times out.
set -o pipefail

root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
matrix="$root/tests/ci-matrix.txt"
self="$root/tests/run-all.sh"
default_timeout=300

only=""
timeout_s=$default_timeout
list_only=0

usage() {
  cat <<'EOF'
Usage: tests/run-all.sh [--list] [--only <name>] [--timeout <sec>]

  --list            Print the tests that would run, with their system note.
  --only <name>     Run only <name> (with or without .sh).
  --timeout <sec>   Seconds allowed for each test (default: 300).
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --list) list_only=1 ;;
    --only)
      [ $# -ge 2 ] || { printf 'run-all: --only needs a test name\n' >&2; exit 64; }
      only="$2"
      shift
      ;;
    --only=*) only="${1#*=}" ;;
    --timeout)
      [ $# -ge 2 ] || { printf 'run-all: --timeout needs seconds\n' >&2; exit 64; }
      timeout_s="$2"
      shift
      ;;
    --timeout=*) timeout_s="${1#*=}" ;;
    -h | --help) usage; exit 0 ;;
    *) printf 'run-all: unknown option: %s\n' "$1" >&2; usage >&2; exit 64 ;;
  esac
  shift
done

case "$timeout_s" in
  '' | *[!0-9]*)
    printf 'run-all: --timeout must be a number of seconds, not %s\n' "$timeout_s" >&2
    exit 64
    ;;
esac

# The host system, in the words ci-matrix.txt uses.
host_os=$(uname -s)
case "$host_os" in
  Linux) host_key="linux" ;;
  Darwin) host_key="macos" ;;
  MINGW* | MSYS* | CYGWIN*) host_key="windows" ;;
  *) host_key="unknown" ;;
esac

# The note for one test from ci-matrix.txt: "file<TAB>systems<TAB>note".
# systems is a comma list such as "linux,macos,windows" or "macos".
matrix_row() {
  local name="$1" line
  [ -f "$matrix" ] || return 0
  while IFS="$(printf '\t')" read -r f systems note; do
    case "$f" in
      '' | \#*) continue ;;
    esac
    if [ "$f" = "$name" ]; then
      printf '%s\t%s\n' "$systems" "$note"
      return 0
    fi
  done <"$matrix"
  printf '\t\n'
}

# bash 3.2 watchdog for hosts without GNU timeout. Runs the command in the
# background, waits up to N seconds, then kills the whole process group.
run_with_watchdog() { # <seconds> <command...>
  local secs="$1"; shift
  "$@" &
  local pid=$! waited=0
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$waited" -ge "$secs" ]; then
      # No setsid here: kill the child only. A test that spawns its own
      # children is killed by `timeout -k` on hosts that have it; the
      # watchdog is the fallback for macOS, where tests do not daemonise.
      kill -TERM "$pid" 2>/dev/null || true
      sleep 1
      kill -KILL "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      return 124
    fi
    sleep 1
    waited=$((waited + 1))
  done
  wait "$pid"
  return $?
}

run_one() { # <seconds> <output-file> <command...>
  local secs="$1" out="$2"; shift 2
  if command -v timeout >/dev/null 2>&1; then
    timeout -k 5 "$secs" "$@" >"$out" 2>&1
    return $?
  fi
  run_with_watchdog "$secs" "$@" >"$out" 2>&1
  return $?
}

# Collect the tests.
found=""
for f in "$root"/tests/*.sh; do
  [ -f "$f" ] || continue
  [ "$f" = "$self" ] && continue
  # gui-lib.sh only forwards to gui-lib.mjs with node; the .mjs checks run
  # through it, so it stays in the list only when node is present. The matrix
  # note says the same. (run-all also skips it when node is missing.)
  found="$found $f"
done

if [ -n "$only" ]; then
  case "$only" in
    *.sh) only_name="$only" ;;
    *) only_name="$only.sh" ;;
  esac
else
  only_name=""
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-runall.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT INT TERM

printf '%-24s %-10s %6s %6s  %s\n' "TEST" "RESULT" "SEC" "FAILS" "LAST LINE"
printf '%s\n' "--------------------------------------------------------------------------------"

total=0
passed=0
failed=0
skipped=0
summary_file="$work/summary.tsv"
: >"$summary_file"
failed_list="$work/failed-list.txt"
: >"$failed_list"

for f in $found; do
  base=$(basename "$f")
  [ -n "$only_name" ] && [ "$base" != "$only_name" ] && continue
  total=$((total + 1))

  row=$(matrix_row "$base")
  systems=$(printf '%s' "$row" | cut -f1)
  note=$(printf '%s' "$row" | cut -f2-)

  # Decide whether this system can run the test.
  skip_reason=""
  if [ -n "$systems" ]; then
    case ",$systems," in
      *",$host_key,"*) ;;
      *) skip_reason="$note" ;;
    esac
  fi
  if [ "$base" = "gui-lib.sh" ] && ! command -v node >/dev/null 2>&1; then
    skip_reason="needs node"
  fi

  if [ "$list_only" = "1" ]; then
    if [ -n "$skip_reason" ]; then
      printf '%-24s %-10s %6s %6s  %s\n' "$base" "SKIP" "-" "-" "$skip_reason"
      printf '%s\t%s\t%s\t%s\t%s\n' "$base" "SKIP" "-" "-" "$skip_reason" >>"$summary_file"
    else
      printf '%-24s %-10s %6s %6s  %s\n' "$base" "LIST" "-" "-" "$note"
      printf '%s\t%s\t%s\t%s\t%s\n' "$base" "LIST" "-" "-" "$note" >>"$summary_file"
    fi
    continue
  fi

  if [ -n "$skip_reason" ]; then
    [ -n "$skip_reason" ] || skip_reason="not supported on $host_key"
    printf '%-24s %-10s %6s %6s  %s\n' "$base" "SKIP" "-" "-" "$skip_reason"
    printf '%s\t%s\t%s\t%s\t%s\n' "$base" "SKIP" "-" "-" "$skip_reason" >>"$summary_file"
    skipped=$((skipped + 1))
    continue
  fi

  out="$work/$base.out"
  start_s=$(date +%s)
  run_one "$timeout_s" "$out" bash "$f"
  rc=$?
  end_s=$(date +%s)
  secs=$((end_s - start_s))
  [ "$secs" -lt 0 ] && secs=0

  last=$(tail -n 1 "$out" 2>/dev/null | cut -c1-80)
  if [ "$rc" = "124" ] || [ "$rc" = "137" ]; then
    result="TIMEOUT"
    failed=$((failed + 1))
  elif [ "$rc" = "0" ]; then
    # A test that prints only SKIP lines still exits 0; keep PASS.
    result="PASS"
    passed=$((passed + 1))
  else
    result="FAIL"
    failed=$((failed + 1))
  fi
  fails=$(grep -c '^FAIL' "$out" 2>/dev/null || true)
  [ -n "$fails" ] || fails=0
  printf '%-24s %-10s %6s %6s  %s\n' "$base" "$result" "$secs" "$fails" "$last"
  printf '%s\t%s\t%s\t%s\n' "$base" "$result" "$secs" "$fails" >>"$summary_file"

  if [ "$result" != "PASS" ]; then
    printf '%s\n' "$base" >>"$failed_list"
    printf '%s\n' "----- $base: every FAIL/SKIP/not ok line -----"
    grep -E '^FAIL|^SKIP|^not ok' "$out" 2>/dev/null || true
    printf '%s\n' "----- $base: last 10 lines -----"
    tail -n 10 "$out" 2>/dev/null
    printf '%s\n' "----- end of $base -----"
  fi
done

printf '%s\n' "--------------------------------------------------------------------------------"
printf 'run-all: %s test(s), %s passed, %s failed, %s skipped (host: %s, per-test timeout: %ss)\n' \
  "$total" "$passed" "$failed" "$skipped" "$host_key" "$timeout_s"

# The same table for a CI summary file, when the caller asks for it.
if [ -n "${RUN_ALL_SUMMARY:-}" ]; then
  {
    printf '### tests/run-all.sh on %s\n\n' "$host_key"
    printf '| Test | Result | Seconds | FAILS |\n| --- | --- | --- | --- |\n'
    while IFS="$(printf '\t')" read -r b r s n rest; do
      [ -n "$b" ] || continue
      printf '| %s | %s | %s | %s |\n' "$b" "$r" "$s" "$n"
    done <"$summary_file"
    while IFS= read -r fb; do
      [ -n "$fb" ] || continue
      printf '\n#### %s failed\n\nReproduce: `bash tests/%s`\n\n' "$fb" "$fb"
      printf '%s\n' '```text'
      grep -E '^FAIL|^SKIP|^not ok' "$work/$fb.out" 2>/dev/null || true
      printf '%s\n' '```'
    done <"$failed_list"
  } >"$RUN_ALL_SUMMARY"
fi

if [ "$list_only" = "1" ]; then
  exit 0
fi
if [ -n "$only_name" ] && [ "$total" = "0" ]; then
  printf 'run-all: no test named %s found in tests/
' "$only_name" >&2
  exit 64
fi
if [ "$failed" -gt 0 ]; then
  exit 1
fi
exit 0
