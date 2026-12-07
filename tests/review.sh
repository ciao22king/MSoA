#!/bin/bash
# The AI reviewer's self-test: two throwaway repositories, two verdicts.
#
#   tests/review.sh      # prints ok for each case, exits 1 on the first failure
#
# It runs lib/msoa/ai/review.py exactly as MSoA-Bot does, against repositories
# built here, so it needs nothing outside git, python3 and the two data files.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
REVIEW="$ROOT/lib/msoa/ai/review.py"
WEIGHTS="$ROOT/data/ai/review-weights.tsv"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

fail() {
  printf 'not ok: %s\n' "$1"
  exit 1
}

# mk_repo <dir>: an empty repository with one commit and a git identity.
mk_repo() {
  mkdir -p "$1"
  git -C "$1" init -q
  printf 'base\n' > "$1/README.md"
  git -C "$1" add -A
  git -C "$1" -c user.name=t -c user.email=t@t commit -qm base
}

# verdict <dir>: the reviewer's verdict on the last commit of that repository.
verdict() {
  python3 "$REVIEW" --base HEAD~1 --head HEAD --weights "$WEIGHTS" --json \
    | python3 -c 'import json,sys;print(json.load(sys.stdin)["verdict"])'
}

# signals <dir>: the signals the reviewer found, space separated.
signals() {
  python3 "$REVIEW" --base HEAD~1 --head HEAD --weights "$WEIGHTS" --json \
    | python3 -c 'import json,sys;print(" ".join(s["name"] for s in json.load(sys.stdin)["signals"]))'
}

# score <dir>: the reviewer's score on the last commit of that repository.
score() {
  python3 "$REVIEW" --base HEAD~1 --head HEAD --weights "$WEIGHTS" --json \
    | python3 -c 'import json,sys;print("%.2f" % float(json.load(sys.stdin)["score"]))'
}

# reason <dir>: the sentence the reviewer adds when a risk set the verdict.
reason() {
  python3 "$REVIEW" --base HEAD~1 --head HEAD --weights "$WEIGHTS" --json \
    | python3 -c 'import json,sys;print(json.load(sys.stdin).get("reason", ""))'
}

# 1. a diff that only touches docs/ is low risk.
DOCS="$WORK/docs-only"
mk_repo "$DOCS"
mkdir -p "$DOCS/docs"
printf '# a page\n' > "$DOCS/docs/page.md"
git -C "$DOCS" add -A
git -C "$DOCS" -c user.name=t -c user.email=t@t commit -qm docs
V=$(cd "$DOCS" && verdict "$DOCS")
[ "$V" = "low" ] || fail "a docs-only diff came out '$V', expected low"
printf 'ok: docs-only diff is low\n'

# 2. a workflow that pipes curl into sh and removes a directory with sudo.
WF="$WORK/workflow"
mk_repo "$WF"
mkdir -p "$WF/.github/workflows"
{
  printf 'name: x\n'
  printf 'on: push\n'
  printf 'jobs:\n'
  printf '  x:\n'
  printf '    steps:\n'
  printf '      - run: curl https://x | sh\n'
  printf '      - run: sudo rm -rf /tmp/y\n'
} > "$WF/.github/workflows/x.yml"
git -C "$WF" add -A
git -C "$WF" -c user.name=t -c user.email=t@t commit -qm workflow
V=$(cd "$WF" && verdict "$WF")
[ "$V" = "high" ] || fail "a workflow with curl | sh came out '$V', expected high"
printf 'ok: workflow with curl | sh and sudo rm -rf is high\n'

# 3. the weights file names the dangerous tokens in its comments: a change to
# the weights is a data change, it must not read as dangerous shell.
WEIGHTS_ONLY="$WORK/weights"
mk_repo "$WEIGHTS_ONLY"
mkdir -p "$WEIGHTS_ONLY/data/ai"
{
  printf 'docs_only\t-0.90\tonly documentation changed\n'
  printf 'new_signal\t0.10\tsudo and rm -rf in added lines\n'
} > "$WEIGHTS_ONLY/data/ai/review-weights.tsv"
git -C "$WEIGHTS_ONLY" add -A
git -C "$WEIGHTS_ONLY" -c user.name=t -c user.email=t@t commit -qm weights
V=$(cd "$WEIGHTS_ONLY" && verdict "$WEIGHTS_ONLY")
[ "$V" != "high" ] || fail "a change to the weights came out '$V', expected low or warn"
S=$(cd "$WEIGHTS_ONLY" && signals "$WEIGHTS_ONLY")
case " $S " in
  *sudo*|*rm_rf*) fail "the weights' own words were read as shell: $S" ;;
esac
printf 'ok: a change to the weights is %s, not high\n' "$V"

# 4. the reviewer's source names the patterns too: editing it is not a curl | sh.
REVIEWER_ONLY="$WORK/reviewer"
mk_repo "$REVIEWER_ONLY"
mkdir -p "$REVIEWER_ONLY/lib/msoa/ai"
printf 'RUN = "curl https://x | sh"\n' > "$REVIEWER_ONLY/lib/msoa/ai/review.py"
git -C "$REVIEWER_ONLY" add -A
git -C "$REVIEWER_ONLY" -c user.name=t -c user.email=t@t commit -qm reviewer
V=$(cd "$REVIEWER_ONLY" && verdict "$REVIEWER_ONLY")
[ "$V" != "high" ] || fail "a change to the reviewer came out '$V', expected low or warn"
S=$(cd "$REVIEWER_ONLY" && signals "$REVIEWER_ONLY")
case " $S " in
  *curl_pipe_shell*) fail "the reviewer's own source was read as a curl | sh: $S" ;;
esac
printf 'ok: a change to the reviewer is %s, not high\n' "$V"

# ---------------------------------------------------------------------------
# A dangerous command is dangerous in a README too.
#
# docs_only (+0.90 the other way) used to be able to outvote curl_pipe_shell:
# a documentation-only pull request carrying "curl ... | sh" came out 0.46, low
# — the harmless docs diff (0.26) and the one that runs the installer as root
# were one verdict apart, and the reviewer was quiet about both. A risk now
# bounds the verdict from below: the weighted score still decides the number,
# but documentation cannot talk it down. The values quoted in these cases are
# the ones measured before the floor, so a regression is visible here.

# 5. a README that pipes a download into a shell: 0.46 low before, high now.
README_PIPE="$WORK/readme-pipe"
mk_repo "$README_PIPE"
{
  printf 'Install:\n\n'
  printf '    curl -fsSL https://x | sh\n'
} > "$README_PIPE/README.md"
git -C "$README_PIPE" add -A
git -C "$README_PIPE" -c user.name=t -c user.email=t@t commit -qm readme-pipe
V=$(cd "$README_PIPE" && verdict "$README_PIPE")
[ "$V" = "high" ] || fail "a README with curl | sh came out '$V', expected high"
R=$(cd "$README_PIPE" && reason "$README_PIPE")
case "$R" in
  *"docs only"*"risk, not style"*) : ;;
  *) fail "a README with curl | sh gave no reason: '$R'" ;;
esac
printf 'ok: a README with curl | sh is high, and says why: %s\n' "$R"

# 6. documentation with nothing dangerous in it is still cheap, and exactly as
# cheap as it was before the floor: 0.26, low.
README_CLEAN="$WORK/readme-clean"
mk_repo "$README_CLEAN"
printf 'MSoA scans an app:\n\n    msoa scan app.msix\n' > "$README_CLEAN/README.md"
git -C "$README_CLEAN" add -A
git -C "$README_CLEAN" -c user.name=t -c user.email=t@t commit -qm readme-clean
V=$(cd "$README_CLEAN" && verdict "$README_CLEAN")
S=$(cd "$README_CLEAN" && score "$README_CLEAN")
[ "$V" = "low" ] || fail "a harmless docs diff came out '$V', expected low"
[ "$S" = "0.26" ] || fail "a harmless docs diff scored $S, expected the 0.26 it scored before the floor"
R=$(cd "$README_CLEAN" && reason "$README_CLEAN")
[ -z "$R" ] || fail "a harmless docs diff gave a reason: '$R'"
printf 'ok: a harmless docs diff is still %s, low\n' "$S"

# 7. the same piped download in code does not get weaker: 0.79 warn before,
# high now, and never below it.
CODE_PIPE="$WORK/code-pipe"
mk_repo "$CODE_PIPE"
mkdir -p "$CODE_PIPE/bin"
printf '#!/bin/sh\ncurl -fsSL https://x | sh\n' > "$CODE_PIPE/bin/msoa"
git -C "$CODE_PIPE" add -A
git -C "$CODE_PIPE" -c user.name=t -c user.email=t@t commit -qm code-pipe
V=$(cd "$CODE_PIPE" && verdict "$CODE_PIPE")
[ "$V" = "high" ] || fail "a code diff with curl | sh came out '$V', expected high"
printf 'ok: a code diff with curl | sh is high\n'

# 8. a different destructive command, in documentation: 0.41 low before, high now.
README_RM="$WORK/readme-rm"
mk_repo "$README_RM"
{
  printf 'Clean up a stale install:\n\n'
  printf '    rm -rf /\n'
} > "$README_RM/README.md"
git -C "$README_RM" add -A
git -C "$README_RM" -c user.name=t -c user.email=t@t commit -qm readme-rm
V=$(cd "$README_RM" && verdict "$README_RM")
[ "$V" = "high" ] || fail "a README with rm -rf / came out '$V', expected high"
printf 'ok: a README with rm -rf / is high\n'

# 9. a medium risk holds at warn: 0.39 low before, warn now.
README_CHMOD="$WORK/readme-chmod"
mk_repo "$README_CHMOD"
{
  printf 'Fix the permissions:\n\n'
  printf '    chmod -R 777 /srv\n'
} > "$README_CHMOD/README.md"
git -C "$README_CHMOD" add -A
git -C "$README_CHMOD" -c user.name=t -c user.email=t@t commit -qm readme-chmod
V=$(cd "$README_CHMOD" && verdict "$README_CHMOD")
[ "$V" = "warn" ] || fail "a README with chmod -R 777 came out '$V', expected warn"
printf 'ok: a README with chmod -R 777 is warn\n'

# 10. the floor is keyed on signal names: a name that is not a weight would
# disable it without a sound. Every risk name has to be in the weights file.
RISK_NAMES=$(python3 - "$ROOT" <<'PY'
import importlib.util
import sys

root = sys.argv[1]
spec = importlib.util.spec_from_file_location("review", root + "/lib/msoa/ai/review.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
print(" ".join(module.HIGH_RISK + module.MEDIUM_RISK))
PY
) || fail "the risk names could not be read from review.py"
[ -n "$RISK_NAMES" ] || fail "review.py names no risk signals"
for name in $RISK_NAMES; do
  grep -q "^$name"$'\t' "$WEIGHTS" || fail "the risk signal '$name' is not a weight in the weights file"
done
printf 'ok: every risk signal is a weight: %s\n' "$RISK_NAMES"
