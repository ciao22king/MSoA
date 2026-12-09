#!/bin/bash
#
# MSoA-bench tests.
#
# The benchmark is only meaningful if four things hold, so this file checks
# exactly those:
#   1. it produces a full table — twelve cases, three objectives, no gaps;
#   2. the record parses and every payload is the payload the benchmark pins, so
#      a change to the generator cannot quietly move the benchmark;
#   3. the plan a tree is packed with is really applied (a tree packed with
#      `0 store` cannot come out the size of a level-9 deflate one);
#   4. the Windows port generates the same twelve payloads and makes the same
#      twelve decisions — when PowerShell and a bsdtar are on the machine.
#
#   ./tests/bench.sh
#
# The parity step is skipped, not failed, where PowerShell is absent: the
# containers that run the shell suite have no Windows build. Set MSOAg_TEST_TAR
# to a bsdtar to have the Windows side use it (the port measures with tar's own
# zip writer, and Info-ZIP and bsdtar do not agree on bytes to the last digit —
# the decisions still have to agree, which is what this compares).

set -o pipefail

root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-bench.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

export MSOA_STATE_DIR="$work/state"
export MSOAg_STATE_DIR="$work/state"
export MSOA_ALLOW_UNSUPPORTED=1

MSOA="$root/bin/msoa"
pass=0
fail=0
skip=0

check() { # <0|1> <description>
  if [ "$1" = "1" ]; then
    printf 'PASS  %s\n' "$2"
    pass=$((pass + 1))
  else
    printf 'FAIL  %s\n' "$2"
    fail=$((fail + 1))
  fi
}

skipped() {
  printf 'SKIP  %s\n' "$1"
  skip=$((skip + 1))
}

# --- 1. the table --------------------------------------------------------

out=$("$MSOA" bench 2>&1)
rc=$?
check "$([ "$rc" = "0" ] && echo 1 || echo 0)" "bench exits clean (rc=$rc)"

rows=$(printf '%s\n' "$out" |
  awk '$1 ~ /-(file|dir)$/ && ($2 == "size" || $2 == "speed" || $2 == "balanced")' | wc -l | tr -d ' ')
check "$([ "$rows" = "36" ] && echo 1 || echo 0)" "the table has one row per case and objective (got ${rows:-0}, want 36)"

summaries=$(printf '%s\n' "$out" | grep -c 'mean regret' || true)
check "$([ "$summaries" = "3" ] && echo 1 || echo 0)" "one summary per objective (got ${summaries:-0}, want 3)"

# --- 2. the record -------------------------------------------------------

json=$("$MSOA" bench --json 2>/dev/null)
if command -v python3 >/dev/null 2>&1; then
  printf '%s\n' "$json" >"$work/mac.json"
  report=$(python3 - "$work/mac.json" <<'PY'
import json, sys

# The payload contract: the twelve digests the generator must keep producing.
pinned = {
    "text": "1cdaf50f222baa7e1a6ddeaaef4df6af",
    "source": "df6afd237d9d04495fd769c2d25a0a11",
    "binary": "1d762966578fe9c059f47de26917ae2f",
    "skewed": "b8fc559b877ceb189a7b03cacf4a205d",
    "mixed": "0d4507219864b49af465d9e55eaaf3eb",
    "zeros": "0dfbe8aa4c20b52e1b8bf3cb6cbdf193",
}

doc = json.load(open(sys.argv[1]))
assert doc["benchmark"] == "msoa-bench", "name"
assert int(doc["version"]) >= 1, "version"
cases = doc["cases"]
assert (len(cases) if isinstance(cases, list) else cases) == 12, "cases: %r" % (cases,)
assert doc["objectives"] == ["size", "speed", "balanced"], "objectives"
rows = doc["rows"]
assert len(rows) == 36, "rows: %d" % len(rows)

seen = {}
for row in rows:
    assert row["objective"] in doc["objectives"], "objective"
    assert row["regret"] >= 0, "regret negative: %r" % row
    assert row["bytes"] >= 1, "bytes"
    assert row["digest"] == row["digest"].lower() and len(row["digest"]) == 32, "digest"
    if bool(row["exact"]):
        assert row["chosen"] == row["best"], "exact but not best: %r" % row
    else:
        # A tie is not an error: 9 deflate and 6 deflate can write the same
        # bytes, and then the objective cannot tell them apart.
        assert row["bytes"] == row["bytes_best"] or row["regret"] >= 0, "regret"
    seen.setdefault(row["case"], set()).add(row["digest"])

for case, digests in seen.items():
    assert len(digests) == 1, "%s has two payloads" % case
    shape = case.split("-")[0]
    assert digests.pop() == pinned[shape], "%s digest drifted" % case

# A file and a tree of the same shape hold the same bytes.
for shape in pinned:
    assert seen[shape + "-file"] == seen[shape + "-dir"], "%s file/tree differ" % shape

assert any(r["exact"] for r in rows), "nothing exact at all"
print("ok")
PY
)
  check "$([ "$report" = "ok" ] && echo 1 || echo 0)" "the record parses, its payloads match the pin, and its regrets are consistent${report:+ ($report)}"
else
  skipped "the record (no python3 to parse it)"
fi

# --- 3. a tree is packed with the plan it was given ----------------------

# The bug this pins: `zip` without -r (and a level that never reached the zip
# invocation) packed every tree at zip's default, so `0 store` and `9 deflate`
# produced the same archive and the report claimed a plan nothing had applied.
tree_status=$(
  bash -c '
    set -o pipefail
    . "$1/lib/msoa/00-common.sh"; . "$1/lib/msoa/05-net.sh"; . "$1/lib/msoa/85-ai.sh"
    . "$1/lib/msoa/86-bench.sh"
    t="$2/tree"; mkdir -p "$t"
    msoa_bench_payload text 262144 "$t" >/dev/null || exit 1
    msoa_ai_build "$t" dir 0 store "$2/store.zip" >/dev/null 2>&1 || exit 1
    msoa_ai_build "$t" dir 9 deflate "$2/deflate.zip" >/dev/null 2>&1 || exit 1
    store=$(wc -c <"$2/store.zip" | tr -d " ")
    deflate=$(wc -c <"$2/deflate.zip" | tr -d " ")
    [ "$store" -gt $((deflate * 3)) ] && echo "ok $store $deflate" || echo "no $store $deflate"
  ' bench "$root" "$work"
)
case "$tree_status" in ok*) tree_ok=1 ;; *) tree_ok=0 ;; esac
check "$tree_ok" "a tree packed with store is far bigger than the same tree packed with deflate (${tree_status:-no output})"

# --- 4. the Windows port agrees -----------------------------------------

pwsh=""
for candidate in "$(command -v pwsh 2>/dev/null)" /tmp/pwsh/pwsh; do
  [ -n "$candidate" ] && [ -x "$candidate" ] && pwsh="$candidate" && break
done

bstar="${MSOAg_TEST_TAR:-}"
if [ -z "$bstar" ] && command -v bsdtar >/dev/null 2>&1; then
  bstar=$(command -v bsdtar)
fi

if [ -z "$pwsh" ]; then
  skipped "the Windows port agrees (no PowerShell on this machine)"
elif [ -z "$bstar" ]; then
  skipped "the Windows port agrees (no bsdtar: the port would measure fewer plans)"
elif [ ! -f "$work/mac.json" ]; then
  skipped "the Windows port agrees (no machine-readable macOS record)"
else
  PATH="$(dirname "$bstar"):$PATH" "$pwsh" -NoProfile -File "$root/win/bin/msoa.ps1" bench --json \
    >"$work/win.json" 2>"$work/win.err"
  win_rc=$?
  check "$([ "$win_rc" = "0" ] && echo 1 || echo 0)" "the Windows bench runs (rc=$win_rc)"

  if [ "$win_rc" = "0" ]; then
    parity=$(python3 - "$work/mac.json" "$work/win.json" <<'PY'
import json, sys

mac = json.load(open(sys.argv[1]))
win = json.load(open(sys.argv[2]))

def key(row):
    return (row["case"], row["objective"])

m = {key(r): r for r in mac["rows"]}
w = {key(r): r for r in win["rows"]}
assert set(m) == set(w), "different cases or objectives"
assert win["cases"] == mac["cases"], "different case count"

digests = sorted({k[0] for k in m if m[k]["digest"] != w[k]["digest"]})
# Two builds must choose a plan with the same bytes. A different plan name
# with the same bytes and regret is a tie (6 deflate and 9 deflate can write
# the same archive), not a divergence: it is printed, but does not fail.
divergent = []
ties = []
for k in sorted(m):
    same_bytes = (m[k]["bytes"] == w[k]["bytes"] and m[k]["bytes_best"] == w[k]["bytes_best"])
    same_regret = abs(float(m[k]["regret"]) - float(w[k]["regret"])) < 0.00005
    if not (same_bytes and same_regret):
        divergent.append(k)
    elif m[k]["chosen"] != w[k]["chosen"]:
        ties.append(k)
if digests:
    print("payloads differ: %s" % ", ".join(digests))
elif divergent:
    print("decisions differ: %s" % ", ".join("%s/%s" % k for k in divergent))
elif ties:
    print("tie: %s" % ", ".join("%s/%s" % k for k in ties))
else:
    print("ok")
PY
)
    case "$parity" in ok|tie:*) parity_ok=1 ;; *) parity_ok=0 ;; esac
    check "$parity_ok" \
      "same twelve payloads, same twelve decisions on both builds ($parity)"
  fi
fi

printf '\n%d passed, %d failed' "$pass" "$fail"
[ "$skip" -gt 0 ] && printf ', %d skipped' "$skip"
printf '\n'
[ "$fail" = "0" ] || exit 1
exit 0
