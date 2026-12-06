#!/bin/bash
#
# The corpus behind docs/shim-api-priority.md is measured, not typed.
#
#   ./tests/corpus.sh
#
# Two things are checked here, on any host:
#
#   1. the document carries, verbatim, the tables the committed TSVs produce —
#      a table someone edited by hand fails this;
#   2. the corpus definition is well formed: every entry names a permissive
#      licence, a GitHub project and an asset to read.
#
# What cannot be checked here is the reader itself: it is checked against
# `nm -m` on macOS, in tests/shim-api.sh, on the same binary.

set -o pipefail

root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-corpus-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

pass=0
fail=0
check() { # <0|1> <description>
  if [ "$1" = "1" ]; then
    printf 'PASS  %s\n' "$2"
    pass=$((pass + 1))
  else
    printf 'FAIL  %s\n' "$2"
    fail=$((fail + 1))
  fi
}

if ! command -v python3 >/dev/null 2>&1; then
  printf 'SKIP  the corpus tools need python3\n'
  exit 0
fi

# --- 1. the document carries the tables the data produces ------------------

doc="$root/docs/shim-api-priority.md"
if python3 "$root/tools/shim-corpus.py" --check-doc "$doc" \
  --check-table "$root/data/shim/survey.tsv" \
  --check-table "$root/data/shim/survey-2026.tsv" >/dev/null 2>"$work/doc.err"; then
  check 1 "the ranking tables in $(basename "$doc") are the ones the data produces"
else
  check 0 "the ranking tables in $(basename "$doc") are the ones the data produces"
  sed -n '1,10p' "$work/doc.err" >&2
fi

# --- 2. the corpus definition ---------------------------------------------

permissive="MIT Apache-2.0 BSD-2-Clause BSD-3-Clause ISC"
rows=0
bad=""
while IFS=$'\t' read -r name licence repo asset note; do
  case "$name" in '' | '#'*) continue ;; esac
  rows=$((rows + 1))
  case " $permissive " in
    *" $licence "*) ;;
    *) bad="$bad $name($licence)" ;;
  esac
  case "$repo" in
    */*) ;;
    *) bad="$bad $name(no-repo)" ;;
  esac
  [ -n "$asset" ] || bad="$bad $name(no-asset)"
done <"$root/data/shim/corpus.tsv"

[ "$rows" -ge 6 ] && c1=1 || c1=0
check "$c1" "the corpus names at least six apps (found $rows)"
[ -z "$bad" ] && c2=1 || c2=0
check "$c2" "every entry has a permissive licence, a project and an asset${bad:+ (bad:$bad)}"

# The gated frameworks the tables rank must have a public reference to link to,
# which is what the Reference column of the ranking is built from.
if python3 - "$root/data/shim/frameworks.tsv" <<'PY'
import sys

rows = {}
for line in open(sys.argv[1], encoding="utf-8"):
    if not line.strip() or line.startswith("#"):
        continue
    parts = line.rstrip("\n").split("\t")
    if len(parts) >= 3:
        rows[parts[0]] = parts[2]

ranked = set()
for path in ("data/shim/survey.tsv", "data/shim/survey-2026.tsv"):
    for line in open(path, encoding="utf-8"):
        if line.startswith("#") or not line.strip():
            continue
        parts = line.rstrip("\n").split("\t")
        if parts[0] == "app":
            continue
        ranked.add(parts[2])

missing = sorted(name for name in ranked if name not in rows or not rows[name].startswith("http"))
for name in missing:
    print("no reference for %s" % name, file=sys.stderr)
sys.exit(1 if missing else 0)
PY
then
  check 1 "every ranked framework has a public reference"
else
  check 0 "every ranked framework has a public reference"
fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
