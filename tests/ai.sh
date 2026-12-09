#!/bin/bash
#
# MSoA-0.5B tests.
#
# The optimiser is only worth having if three things are true, so this file
# checks exactly those:
#   1. it activates from a sentence, not only from a subcommand;
#   2. the plan it picks is the one that wins for the objective it heard, on a
#      payload where the answer is not a matter of opinion;
#   3. the archive it writes contains the same tree it read, verified by unzip.
#
#   ./tests/ai.sh

set -o pipefail

root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-ai.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

export MSOA_STATE_DIR="$work/state"
export MSOAg_STATE_DIR="$work/state"
export MSOA_ALLOW_UNSUPPORTED=1
export MSOA_LANG=en

MSOA="$root/bin/msoa"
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

contains() {
  case "$1" in
    *"$2"*) return 0 ;;
  esac
  return 1
}

# --- payloads -------------------------------------------------------------

mkdir -p "$work/text" "$work/random" "$work/junk"
i=1
while [ "$i" -le 25 ]; do
  printf 'msoa optimization transcript, plan %s, measured bytes per level\n' "$i" \
    >"$work/text/f$i.txt"
  i=$((i + 1))
done
# 400 KiB of incompressible bytes: every deflate level only adds overhead.
head -c 400000 /dev/urandom >"$work/random/blob.bin"

printf 'x\n' >"$work/junk/keep.txt"
printf 'finder junk\n' >"$work/junk/.DS_Store"
mkdir -p "$work/junk/__MACOSX"
printf 'resource fork\n' >"$work/junk/__MACOSX/._keep.txt"

# --- 1. activation from a sentence ---------------------------------------

out=$("$MSOA" "ottimizza questa cartella" "$work/text" --goal size 2>&1)
check "$(contains "$out" 'MSoA-0.5B' && echo 1 || echo 0)" \
  "a sentence activates the optimiser"
check "$(contains "$out" 'objective      size' && echo 1 || echo 0)" \
  "the objective is read from the sentence/flag"

first_plan=$(printf '%s\n' "$out" | awk '/^ +-?[0-9.]+ +level/ { print $3 " " $4; exit }')
# Whatever the method, "make it smaller" on a compressible tree must ask for the
# strongest level: bzip2 is smaller on larger text, deflate 9 on small trees.
case "$first_plan" in "9 deflate" | "9 bzip2") plan_ok=1 ;; *) plan_ok=0 ;; esac
check "$plan_ok" "compressible text chooses level 9 (got: ${first_plan:-none})"

check "$(contains "$out" 'unzip -t passed' && echo 1 || echo 0)" \
  "the archive it wrote verifies with unzip -t"

# --- 2. the plan really is the best one for this payload ------------------

# Same payload, every plan, straight from the runtime: the winner must match
# what the command chose, otherwise the report would be a story, not a result.
prof="$work/profile.txt"
{
  printf 'kind dir\n'
  printf 'bytes %s\n' "$(du -sk "$work/text" | awk '{ print $1 * 1024 }')"
  printf 'entries %s\n' "$(find "$work/text" -type f | wc -l | tr -d ' ')"
  printf 'text_ratio 1.0000\n'
  printf 'gzip_ratio 0.2000\n'
  printf 'cores 2\n'
  printf 'goal size\n'
} >"$prof"
ranked=$( {
  cat "$prof"
  printf 'plan 0 store\nplan 1 deflate\nplan 6 deflate\nplan 9 deflate\n'
} | awk -v model="$root/data/ai/student.tsv" -f "$root/lib/msoa/ai/score.awk" | sort -rn)
awk_best=$(printf '%s\n' "$ranked" | head -1 | cut -f2,3 | tr '\t' ' ')
case "$awk_best" in "9 deflate" | "9 bzip2") awk_ok=1 ;; *) awk_ok=0 ;; esac
check "$awk_ok" "score.awk alone picks level 9 for a text tree (got: $awk_best)"
check "$([ "$(printf '%s\n' "$ranked" | wc -l | tr -d ' ')" = "4" ] && echo 1 || echo 0)" \
  "score.awk scores every candidate plan"

# --- 3. incompressible payload: the plan must change ---------------------

out=$("$MSOA" optimize "$work/random" --goal speed 2>&1)
first_plan=$(printf '%s\n' "$out" | awk '/^ +-?[0-9.]+ +level/ { print $3 " " $4; exit }')
check "$([ "$first_plan" = "0 store" ] && echo 1 || echo 0)" \
  "incompressible payload for speed chooses store (got: ${first_plan:-none})"
# Store adds the per-file headers and the central directory, nothing else. The
# ratio is measured against the apparent payload size now, not `du`'s 1 KB
# blocks, so the honest band is 100-102% rather than "under 100%".
ratio=$(printf '%s\n' "$out" | sed -n 's/^ *ratio *\([0-9][0-9]*\)% of the original.*/\1/p' | head -1)
check "$([ -n "$ratio" ] && [ "$ratio" -ge 98 ] && [ "$ratio" -le 102 ] && echo 1 || echo 0)" \
  "storing an incompressible payload does not inflate it (ratio ${ratio:-?}%)"

# --- 4. the bytes survive ------------------------------------------------

mkdir -p "$work/out"
"$MSOA" optimize "$work/text" --goal size -o "$work/out" >/dev/null 2>&1
zip_file="$work/out/text-optimized.zip"
check "$([ -f "$zip_file" ] && echo 1 || echo 0)" "the archive lands where -o points"
if [ -f "$zip_file" ]; then
  mkdir -p "$work/unzipped"
  ( cd "$work/unzipped" && unzip -q "$zip_file" )
  if diff -r "$work/text" "$work/unzipped" >/dev/null 2>&1; then
    check 1 "the extracted tree is identical to the source"
  else
    check 0 "the extracted tree is identical to the source"
  fi
fi

# The layout win/lib/85-ai.ps1 has to reproduce byte for byte in names: the
# contents of a tree at the root, no "./" prefix, one entry per directory and,
# for a single file, just its name. If this changes, change the port too.
mkdir -p "$work/layout/sub" "$work/layout/empty"
printf 'alpha\n' >"$work/layout/a.txt"
printf 'beta\n' >"$work/layout/sub/b.txt"
"$MSOA" optimize "$work/layout" --goal size -o "$work/layoutout" >/dev/null 2>&1
layout=$(unzip -Z1 "$work/layoutout/layout-optimized.zip" 2>/dev/null | sort | tr '\n' ' ')
check "$([ "$layout" = "a.txt empty/ sub/ sub/b.txt " ] && echo 1 || echo 0)" \
  "a directory is packed as its contents, with folder entries (got: ${layout:-nothing})"
printf 'one file\n' >"$work/single.bin"
"$MSOA" optimize "$work/single.bin" --goal speed -o "$work/singleout" >/dev/null 2>&1
single=$(unzip -Z1 "$work/singleout/single.bin-optimized.zip" 2>/dev/null | tr '\n' ' ')
check "$([ "$single" = "single.bin " ] && echo 1 || echo 0)" \
  "a single file is packed under its own name (got: ${single:-nothing})"

# --- 5. overwrite protection and --force --------------------------------

rc=0
"$MSOA" optimize "$work/text" --goal size -o "$work/out" >/dev/null 2>&1 || rc=$?
check "$([ "$rc" = "1" ] && echo 1 || echo 0)" "an existing output is not overwritten without --force"
rc=0
"$MSOA" optimize "$work/text" --goal size -o "$work/out" --force >/dev/null 2>&1 || rc=$?
check "$([ "$rc" = "0" ] && echo 1 || echo 0)" "--force replaces it"

# --- 6. dry run writes nothing ------------------------------------------

rm -rf "$work/drystate" "$work/dryout"
out=$(MSOA_STATE_DIR="$work/drystate" MSOAg_STATE_DIR="$work/drystate" \
  "$MSOA" ottimizza "$work/text" -n -o "$work/dryout" 2>&1)
check "$(contains "$out" 'dry run' && echo 1 || echo 0)" "dry run says so"
check "$([ ! -e "$work/dryout" ] && echo 1 || echo 0)" "dry run writes no archive"

# --- 7. json record ------------------------------------------------------

# --json puts the human report on stderr, so stdout must be JSON and nothing else.
json=$(MSOA_STATE_DIR="$work/jsonstate" MSOAg_STATE_DIR="$work/jsonstate" \
  "$MSOA" optimize "$work/text" --goal speed --json 2>/dev/null)
case "$json" in
  *'"model": "msoa-0.5b"'*) check 1 "the plan record is JSON and names the model" ;;
  *) check 0 "the plan record is JSON and names the model" ;;
esac
if command -v python3 >/dev/null 2>&1; then
  if printf '%s\n' "$json" | python3 -c 'import json,sys; json.load(sys.stdin)' 2>/dev/null; then
    check 1 "the plan record parses as JSON"
  else
    check 0 "the plan record parses as JSON"
  fi
fi

# --- 8. junk stripping ---------------------------------------------------

"$MSOA" optimize "$work/junk" --goal size --strip-junk -o "$work/junkout" >/dev/null 2>&1
if [ -f "$work/junkout/junk-optimized.zip" ]; then
  listing=$(unzip -Z1 "$work/junkout/junk-optimized.zip")
  case "$listing" in
    *DS_Store* | *__MACOSX*) check 0 "--strip-junk drops Finder metadata" ;;
    *) check 1 "--strip-junk drops Finder metadata" ;;
  esac
else
  check 0 "--strip-junk drops Finder metadata"
fi

# --- 9. the web layer, offline ------------------------------------------

out=$(MSOA_OFFLINE=1 "$MSOA" ai --learn "how to make a dmg smaller" 2>&1)
rc=$?
check "$(contains "$out" 'offline' || contains "$out" 'no answer' && echo 1 || echo 0)" \
  "offline mode says it could not reach the web"
check "$([ "$rc" = "1" ] && echo 1 || echo 0)" "offline research reports failure instead of pretending"

check "$(contains "$(MSOA_OFFLINE=1 "$MSOA" ai -k 2>&1)" 'knowledge' && echo 1 || echo 0)" \
  "--knowledge lists what has been learned"

# --- 10. research parsing, from a fixture -------------------------------

cat >"$work/results.html" <<'HTML'
<div class="result"><a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fzip&amp;rut=abc">How zip levels work</a></div>
<div class="result"><a rel="nofollow" class="result-link" href="https://example.org/optimize">Optimising an archive</a></div>
HTML
parsed=$(bash -c ". '$root/lib/msoa/00-common.sh'; . '$root/lib/msoa/05-net.sh'; . '$root/lib/msoa/85-ai.sh'; msoa_ai_parse_results '$work/results.html'")
check "$(contains "$parsed" 'https://example.com/zip' && echo 1 || echo 0)" \
  "search results are parsed and the redirect is unwrapped"
check "$(contains "$parsed" 'Optimising an archive' && echo 1 || echo 0)" \
  "both result markup variants are understood"

# --- 11. unknown commands are still unknown -----------------------------

rc=0
"$MSOA" frobnicate >/dev/null 2>&1 || rc=$?
check "$([ "$rc" = "64" ] && echo 1 || echo 0)" "an unrelated word is not treated as a request"

check "$(contains "$("$MSOA" help ai 2>&1)" 'MSoA-0.5B' && echo 1 || echo 0)" \
  "msoa help ai documents the optimiser"

# --- 12. the model is finite, separating, and retrainable ---------------

if grep -qE '(^|[^a-z])nan|inf' "$root/data/ai/student.tsv"; then
  check 0 "the shipped model has only finite weights"
else
  check 1 "the shipped model has only finite weights"
fi

# A model whose scores are all equal would look fine and decide nothing, which is
# exactly what a broken gradient produced during development.
spread=$(printf 'kind dir\nbytes 126976\nentries 30\ntext_ratio 1.0000\ngzip_ratio 0.1676\ncores 2\ngoal size\nplan 0 store\nplan 1 deflate\nplan 6 deflate\nplan 9 deflate\n' |
  awk -v model="$root/data/ai/student.tsv" -f "$root/lib/msoa/ai/score.awk" |
  awk 'NR == 1 { max = $1; min = $1 }
       { if ($1 > max) max = $1; if ($1 < min) min = $1 }
       END { printf "%.6f", max - min }')
check "$(awk -v s="$spread" 'BEGIN { print (s > 0.01) ? 1 : 0 }')" \
  "the model separates the plans (score spread $spread)"

if command -v python3 >/dev/null 2>&1; then
  # The trainer and the awk runtime must agree, check by check: this is what
  # caught a 1-based/0-based index mismatch between them.
  parity=$(cd "$root" && python3 - "$work" <<'PY'
import subprocess, sys
sys.path.insert(0, 'lib/msoa/ai')
import train as T
model = 'data/ai/student.tsv'
dims = []
for line in open(model):
    if line.startswith('DIMS'):
        dims = [int(x) for x in line.rstrip('\n').split('\t')[1:]]
net = T.Net(dims, __import__('random').Random(0))
for line in open(model):
    if line.startswith('#') or not line.strip() or line.startswith('DIMS'):
        continue
    f = line.rstrip('\n').split('\t')
    layer = int(f[0][1:]) - 1
    if f[0].startswith('W'):
        net.w[layer][int(f[1]) - 1][int(f[2]) - 1] = float(f[3])
    else:
        net.b[layer][int(f[1]) - 1] = float(f[2])
profiles = [
    dict(bytes=126976, entries=30, kind='dir', text_ratio=1.0, gzip_ratio=0.17, cores=2),
    dict(bytes=4194304, entries=1, kind='file', text_ratio=0.35, gzip_ratio=1.0, cores=2),
]
plans = [(0, 'store'), (1, 'deflate'), (6, 'deflate'), (9, 'deflate')]
bad = 0
for prof in profiles:
    for goal in ('size', 'speed', 'balanced'):
        py = {}
        for level, method in plans:
            row = dict(prof)
            row['goal'] = goal
            py[(level, method)] = net.forward(T.features_vec(row, level, method))[0]
        inp = ['%s %s' % (k, v) for k, v in prof.items()] + ['goal ' + goal]
        inp += ['plan %d %s' % (l, m) for l, m in plans]
        out = subprocess.run(['awk', '-v', 'model=' + model, '-f', 'lib/msoa/ai/score.awk'],
                             input='\n'.join(inp) + '\n', capture_output=True, text=True)
        aw = {}
        for line in out.stdout.strip().split('\n'):
            s, l, m = line.split('\t')
            aw[(int(l), m)] = float(s)
        if max(py, key=py.get) != max(aw, key=aw.get):
            bad += 1
        if max(abs(py[k] - aw[k]) for k in py) > 1e-3:
            bad += 1
print(bad)
PY
)
  check "$([ "$parity" = "0" ] && echo 1 || echo 0)" \
    "the awk runtime and the trainer choose the same plan"

  # A short run, on purpose: this guards against a model that has stopped
  # learning (a broken gradient gave 0%, and a diverging one gave a fake 100%
  # through nan scores), not against a few points of variance. The honest
  # number is the 5-fold one printed by `msoa ai --train`.
  trained=$(cd "$root" && python3 lib/msoa/ai/train.py --cv-only --folds 2 --epochs 40 2>&1)
  pct=$(printf '%s\n' "$trained" | sed -n 's/.*exact \([0-9.]*\)%.*/\1/p' | head -1)
  check "$(awk -v p="${pct:-0}" 'BEGIN { print (p >= 55) ? 1 : 0 }')" \
    "a short retrain still learns (${pct:-?}% exact, chance is 20%)"
fi

# --- the model is downloadable, and a bad download changes nothing --------

mkdir -p "$work/mirror" "$work/empty"
cp "$root/data/ai/student.tsv" "$work/mirror/student.tsv"
cp "$root/data/ai/student.tsv" "$work/model.tsv"
# file:// keeps this honest offline: the same code path as the real URL.
MSOAg_AI_MODEL="$work/model.tsv" MSOAg_AI_HF="file://$work/mirror" \
  "$MSOA" ai --pull >/dev/null 2>&1
check "$(cmp -s "$work/model.tsv" "$work/mirror/student.tsv" && echo 1 || echo 0)" \
  "ai --pull installs the model from the configured source"

before=$(cksum "$work/model.tsv")
MSOAg_AI_MODEL="$work/model.tsv" MSOAg_AI_HF="file://$work/empty" \
  "$MSOA" ai --pull >/dev/null 2>&1
rc=$?
check "$([ "$rc" -ne 0 ] && [ "$(cksum "$work/model.tsv")" = "$before" ] && echo 1 || echo 0)" \
  "ai --pull keeps the current model when the download fails"

# A file that downloads but is not this model is refused, not installed.
printf 'not a model\n' >"$work/empty/student.tsv"
MSOAg_AI_MODEL="$work/model.tsv" MSOAg_AI_HF="file://$work/empty" \
  "$MSOA" ai --pull >/dev/null 2>&1
rc=$?
check "$([ "$rc" -ne 0 ] && [ "$(cksum "$work/model.tsv")" = "$before" ] && echo 1 || echo 0)" \
  "ai --pull refuses a download that is not the student"

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" = "0" ]
