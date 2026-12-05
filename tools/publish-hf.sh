#!/usr/bin/env bash
# Publish the MSoA-0.5B artifacts to Hugging Face.
#
#   HF_TOKEN=hf_... tools/publish-hf.sh [repo]
#
# Creates the model repo if it does not exist, then sends every file in one
# commit through the NDJSON commit endpoint (the old per-file upload endpoint
# was retired). Re-running it is how the card gets updated.
set -eu

REPO=${1:-${HF_REPO:-Ciao22/MSoA-0.5B}}
: "${HF_TOKEN:?set HF_TOKEN (Settings -> Project settings -> Secrets)}"

root=$(cd "$(dirname "$0")/.." && pwd)
auth="Authorization: Bearer $HF_TOKEN"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# 1. The repo (it answers 200 also when it already exists, which is the norm).
name=${REPO#*/}
curl -s -o "$tmp/create.json" -X POST https://huggingface.co/api/repos/create \
  -H "$auth" -H "Content-Type: application/json" \
  -d "{\"type\":\"model\",\"name\":\"$name\"}" || true

# 2. One commit, one commit message. The body is NDJSON: a header line, then
#    one line per file with base64 content, so nothing needs Git LFS.
ndjson=$tmp/commit.ndjson
printf '{"key":"header","value":{"summary":"MSoA-0.5B: card, weights, runtime, dataset, training code","description":""}}\n' > "$ndjson"
count=0
while read -r src dest; do
  [ -n "$src" ] || continue
  if [ ! -f "$root/$src" ]; then
    printf 'missing %s\n' "$src" >&2
    exit 1
  fi
  printf '{"key":"file","value":{"path":"%s","content":"' "$dest" >> "$ndjson"
  base64 < "$root/$src" | tr -d '\n' >> "$ndjson"
  printf '","encoding":"base64"}}\n' >> "$ndjson"
  count=$((count + 1))
done <<'FILES'
docs/huggingface/README.md README.md
data/ai/student.tsv student.tsv
lib/msoa/ai/score.awk score.awk
lib/msoa/ai/features.py features.py
docs/huggingface/example.py example.py
docs/huggingface/config.json config.json
data/ai/msoa-0.5b.json msoa-0.5b.json
data/ai/optimize.jsonl optimize.jsonl
data/ai/recipes.tsv recipes.tsv
lib/msoa/ai/train.py train/train.py
lib/msoa/ai/dataset.py train/dataset.py
lib/msoa/ai/features.py train/features.py
FILES

printf 'publishing %d files to https://huggingface.co/%s\n' "$count" "$REPO"
code=$(curl -s -o "$tmp/resp.json" -w '%{http_code}' -X POST \
  "https://huggingface.co/api/models/$REPO/commit/main" \
  -H "$auth" -H "Content-Type: application/x-ndjson" --data-binary "@$ndjson")
if [ "$code" = "200" ]; then
  python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));print("commit",d["commitOid"][:12]);print(d["commitUrl"])' "$tmp/resp.json" 2>/dev/null ||
    cat "$tmp/resp.json"
else
  printf 'failed: http %s\n' "$code"
  cat "$tmp/resp.json"
  exit 1
fi
