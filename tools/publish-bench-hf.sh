#!/usr/bin/env bash
# Publish MSoA-bench to Hugging Face as a dataset.
#
#   HF_TOKEN=hf_... tools/publish-bench-hf.sh [repo]
#
# Same shape as tools/publish-hf.sh: create the repo if it is missing, then send
# every file in one commit through the NDJSON endpoint. Re-running it is how the
# card and the records get updated.
set -eu

REPO=${1:-${HF_BENCH_REPO:-Ciao22/MSoA-bench}}
: "${HF_TOKEN:?set HF_TOKEN (Settings -> Project settings -> Secrets)}"

root=$(cd "$(dirname "$0")/.." && pwd)
auth="Authorization: Bearer $HF_TOKEN"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

for f in data/bench/cases.tsv data/bench/results-macos.jsonl \
  data/bench/results-windows.jsonl data/bench/summary.csv docs/huggingface/bench-README.md; do
  if [ ! -f "$root/$f" ]; then
    printf 'missing %s\n' "$f" >&2
    exit 1
  fi
done

name=${REPO#*/}
curl -s -o "$tmp/create.json" -X POST https://huggingface.co/api/repos/create \
  -H "$auth" -H "Content-Type: application/json" \
  -d "{\"type\":\"dataset\",\"name\":\"$name\"}" || true

ndjson=$tmp/commit.ndjson
printf '{"key":"header","value":{"summary":"MSoA-bench: cases, results from both builds","description":""}}\n' >"$ndjson"
count=0
while read -r src dest; do
  [ -n "$src" ] || continue
  printf '{"key":"file","value":{"path":"%s","content":"' "$dest" >>"$ndjson"
  base64 <"$root/$src" | tr -d '\n' >>"$ndjson"
  printf '","encoding":"base64"}}\n' >>"$ndjson"
  count=$((count + 1))
done <<'FILES'
docs/huggingface/bench-README.md README.md
data/bench/cases.tsv cases.tsv
data/bench/results-macos.jsonl results-macos.jsonl
data/bench/results-windows.jsonl results-windows.jsonl
data/bench/summary.csv summary.csv
FILES

printf 'publishing %d files to https://huggingface.co/datasets/%s\n' "$count" "$REPO"
code=$(curl -s -o "$tmp/resp.json" -w '%{http_code}' -X POST \
  "https://huggingface.co/api/datasets/$REPO/commit/main" \
  -H "$auth" -H "Content-Type: application/x-ndjson" --data-binary "@$ndjson")
if [ "$code" = "200" ]; then
  python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));print("commit",d["commitOid"][:12]);print(d["commitUrl"])' "$tmp/resp.json" 2>/dev/null ||
    printf 'commit accepted\n'
  exit 0
fi
printf 'publish failed (HTTP %s):\n' "$code" >&2
cat "$tmp/resp.json" >&2
exit 1
