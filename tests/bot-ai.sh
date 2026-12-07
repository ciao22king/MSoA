#!/bin/bash
# The AI reviewer's row in the bot's comment.
#
#   tests/bot-ai.sh      # prints ok for each case, exits 1 on the first failure
#
# The bot needs gh and a pull request, so nothing here runs it. What runs is the
# reviewer section of .github/msoa-bot/run.sh itself: the block is cut out of the
# file, handed stub pass/warn/fail/skip and a throwaway repository, and the line
# it builds is read back. review.py now explains a verdict its risk floor decided
# ("docs only, but it pipes a download into a shell: risk, not style"), and this
# is where a missing " - ", a field that shifted because the fourth line was
# empty, or a footer that forgot the sentence would show.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
BOT="$ROOT/.github/msoa-bot/run.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

fail_test() {
  printf 'not ok: %s\n' "$1"
  exit 1
}

# The reviewer section, exactly as it stands in run.sh.
BLOCK="$WORK/reviewer-block.sh"
awk '/^# 9\. the AI reviewer/{found=1} found{print} found && /^fi$/{exit}' "$BOT" > "$BLOCK"
[ -s "$BLOCK" ] || fail_test "the AI reviewer section was not found in run.sh"
grep -q 'AI_REASON' "$BLOCK" || fail_test "the section never reads the reviewer's reason"
grep -q '^fi$' "$BLOCK" || fail_test "the section was cut before its end"

# row_script: the harness the section runs under. COMMENT_FOOTER starts from
# BOT_TEST_FOOTER, so the "already has something in it" branch can be reached.
row_script() {
  cat <<'SH'
set -euo pipefail
pass() { printf 'pass|%s\n' "$2"; }
warn() { printf 'warn|%s\n' "$2"; }
fail() { printf 'fail|%s\n' "$2"; }
skip() { printf 'skip|%s\n' "$2"; }
COMMENT_FOOTER="${BOT_TEST_FOOTER:-}"
BASE=HEAD~1
HEAD=HEAD
. ./block.sh
printf 'footer|%s\n' "$COMMENT_FOOTER"
SH
}

# run_row <dir>: run the section in that repository, over its last commit.
run_row() {
  row_script > "$1/row.sh"
  ( cd "$1" && bash row.sh 2>&1 )
}

# field <output> <level>: the message of that level, empty when it never fired.
field() {
  printf '%s\n' "$1" | sed -n "s/^$2|//p"
}

# mk_repo <dir>: a repository with the reviewer in it and one commit to judge.
mk_repo() {
  mkdir -p "$1/lib/msoa/ai" "$1/data/ai"
  git -C "$1" init -q
  cp "$ROOT/lib/msoa/ai/review.py" "$1/lib/msoa/ai/review.py"
  cp "$ROOT/data/ai/review-weights.tsv" "$1/data/ai/review-weights.tsv"
  cp "$BLOCK" "$1/block.sh"
  printf 'base\n' > "$1/README.md"
  git -C "$1" add -A
  git -C "$1" -c user.name=t -c user.email=t@t commit -qm base
}

# 1. a README that pipes a download into a shell: the row is a failure and says
# why the floor decided it.
PIPE="$WORK/pipe"
mk_repo "$PIPE"
{
  printf 'Install:\n\n'
  printf '    curl -fsSL https://x | sh\n'
} > "$PIPE/README.md"
git -C "$PIPE" add -A
git -C "$PIPE" -c user.name=t -c user.email=t@t commit -qm pipe
OUT=$(run_row "$PIPE")
ROW=$(field "$OUT" fail)
case "$ROW" in
  "rischio 0.80 ("*") - docs only, but it pipes a download into a shell: risk, not style") : ;;
  *) fail_test "the row for a README with curl | sh was '$ROW' (output: $OUT)" ;;
esac
printf 'ok: the high row carries the reason: %s\n' "$ROW"

# 2. a harmless README: low, no reason, and the three fields in place — the
# fourth line is empty here, so this is also the check that nothing shifted.
CLEAN="$WORK/clean"
mk_repo "$CLEAN"
printf 'MSoA scans an app:\n\n    msoa scan app.msix\n' > "$CLEAN/README.md"
git -C "$CLEAN" add -A
git -C "$CLEAN" -c user.name=t -c user.email=t@t commit -qm clean
OUT=$(run_row "$CLEAN")
ROW=$(field "$OUT" pass)
[ "$ROW" = "rischio 0.26 (docs_only, touches_docs)" ] \
  || fail_test "the row for a harmless README was '$ROW' (output: $OUT)"
case "$ROW" in
  *" - "*) fail_test "the row for a harmless README carried a reason: $ROW" ;;
esac
printf 'ok: a row without a reason has none: %s\n' "$ROW"

# 3. a warning row: the reason reaches the comment footer too.
CHMOD="$WORK/chmod"
mk_repo "$CHMOD"
{
  printf 'Fix the permissions:\n\n'
  printf '    chmod -R 777 /srv\n'
} > "$CHMOD/README.md"
git -C "$CHMOD" add -A
git -C "$CHMOD" -c user.name=t -c user.email=t@t commit -qm chmod
OUT=$(run_row "$CHMOD")
ROW=$(field "$OUT" warn)
FOOTER=$(field "$OUT" footer)
case "$ROW" in
  *" - docs only, but it makes a path world-writable: risk, not style") : ;;
  *) fail_test "the warn row for a README with chmod -R 777 was '$ROW' (output: $OUT)" ;;
esac
case "$FOOTER" in
  "attenzione: il revisore segnala "*"; docs only, but it makes a path world-writable: risk, not style") : ;;
  *) fail_test "the warn footer was '$FOOTER' (output: $OUT)" ;;
esac
printf 'ok: the warn row and its footer carry the reason\n'

# 4. a footer that already says something keeps it: the reason is added after
# "; " instead of replacing the sentence.
OUT=$(BOT_TEST_FOOTER='attenzione: gia qualcosa' run_row "$CHMOD")
FOOTER=$(field "$OUT" footer)
case "$FOOTER" in
  "attenzione: gia qualcosa; attenzione: il revisore segnala "*"; docs only, but it makes a path world-writable: risk, not style") : ;;
  *) fail_test "a footer that already said something became '$FOOTER' (output: $OUT)" ;;
esac
printf 'ok: an existing footer is kept and extended\n'
