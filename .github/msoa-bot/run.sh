#!/usr/bin/env bash
# MSoA-Bot: check a pull request, comment the verdict and, when every check
# passes and the author has earned it, squash-merge it. The rules are written
# down in README.md next to this script; .github/workflows/msoa-bot.yml calls it.
set -euo pipefail

TRUSTED_AUTHOR="ciao22king"
TRUSTED_LABEL="msoa-bot:trusted"
REJECT_LABEL="msoa-bot:rejected"
MAX_BYTES=$((1024 * 1024))
STATE_FILE=".github/msoa-bot/state.json"

die() { printf 'msoa-bot: %s\n' "$*" >&2; exit 78; }
note() { printf 'msoa-bot: %s\n' "$*"; }

[ -n "${GH_TOKEN:-}" ] || die "GH_TOKEN non impostato: il workflow deve passare secrets.GITHUB_TOKEN"
[ -n "${GITHUB_EVENT_PATH:-}" ] && [ -f "${GITHUB_EVENT_PATH}" ] || die "GITHUB_EVENT_PATH non impostato: il bot gira solo su pull_request"
command -v gh >/dev/null 2>&1 || die "gh non è installato"
command -v git >/dev/null 2>&1 || die "git non è installato"
command -v python3 >/dev/null 2>&1 || die "python3 non è installato"

cd "${GITHUB_WORKSPACE:-$(pwd)}"

# --- The pull request, as the event describes it ------------------------------
event_field() {
  python3 - "$GITHUB_EVENT_PATH" "$1" <<'PY'
import json
import sys

value = json.load(open(sys.argv[1], encoding='utf-8'))
for key in sys.argv[2].split('.'):
    value = value.get(key) if isinstance(value, dict) else None
    if value is None:
        break
if isinstance(value, bool):
    value = 'true' if value else 'false'
print('' if value is None else value)
PY
}

PR=$(event_field pull_request.number)
AUTHOR=$(event_field pull_request.user.login)
DRAFT=$(event_field pull_request.draft)
REPO=$(event_field repository.full_name)
HEAD_BRANCH=$(event_field pull_request.head.ref)
BASE_BRANCH=$(event_field pull_request.base.ref)

[ -n "$PR" ] || die "questo evento non è una pull request"
[ -n "$REPO" ] || die "il repository non è nell'evento"
SEARCH_REPO="${GITHUB_REPOSITORY:-$REPO}"

TMP=$(mktemp -d)
WORKTREE="$TMP/tree"
cleanup() {
  git worktree remove --force "$WORKTREE" >/dev/null 2>&1 || true
  rm -rf "$TMP"
}
trap cleanup EXIT

# --- The table every comment carries -----------------------------------------
ROWS=()
FAILS=()
LEVEL_LINE=""
COMMENT_FOOTER=""

row() {
  local status=$1 name=$2 detail=$3
  detail=${detail//|/\\|}
  ROWS+=("| $name | $status | $detail |")
}
pass() { row PASS "$1" "$2"; }
fail() { row FAIL "$1" "$2"; FAILS+=("**$1**: $2"); }
warn() { row WARN "$1" "$2"; }
skip() { row SKIP "$1" "$2"; }

comment() {
  local conclusion=$1
  local extra=${2:-}
  {
    echo "### MSoA-Bot"
    echo
    if [ -n "$LEVEL_LINE" ]; then
      echo "$LEVEL_LINE"
      echo
    fi
    echo "$conclusion"
    if [ -n "$extra" ]; then
      echo
      echo "$extra"
    fi
    echo
    echo "| Check | Result | Detail |"
    echo "| --- | --- | --- |"
    local r
    for r in "${ROWS[@]}"; do
      echo "$r"
    done
    if [ ${#FAILS[@]} -gt 0 ]; then
      echo
      echo "**Motivi**"
      echo
      for r in "${FAILS[@]}"; do
        echo "- $r"
      done
    fi
    if [ -n "$COMMENT_FOOTER" ]; then
      echo
      echo "$COMMENT_FOOTER"
    fi
  } > "$TMP/comment.md"
  gh pr comment "$PR" --repo "$REPO" --body-file "$TMP/comment.md"
}

# --- Reputation: what this author has already earned in this repository ------
# The only memory is state.json. A reset stamps the moment a trusted author
# broke a check: only pull requests created after that stamp count again.
LEVEL="BASE"
MERGED=0
FORCED="no"

read_reset() {
  python3 - "$STATE_FILE" "$1" <<'PY'
import json
import sys

path, login = sys.argv[1], sys.argv[2]
stamp = ''
try:
    state = json.load(open(path, encoding='utf-8'))
    resets = state.get('resets') if isinstance(state, dict) else None
    stamp = resets.get(login, '') if isinstance(resets, dict) else ''
except Exception:
    stamp = ''
print(stamp if isinstance(stamp, str) else '')
PY
}

count_merged() {
  python3 - "$1" "${2:-}" <<'PY'
import json
import sys

items = json.loads(sys.argv[1])
since = sys.argv[2].strip()
total = 0
for item in items:
    created = item.get('createdAt') or ''
    if since and created and created <= since:
        continue
    total += 1
print(total)
PY
}

if search_json=$(gh search prs --repo "$SEARCH_REPO" --author "$AUTHOR" --merged \
                  --json number,createdAt --limit 100 2>/dev/null); then
  MERGED=$(count_merged "$search_json" "$(read_reset "$AUTHOR")" 2>/dev/null) \
    || MERGED=0
  case "$MERGED" in
    ''|*[!0-9]*) MERGED=0 ;;
  esac
else
  # Fail safe: no answer from the search means this author counts as new.
  MERGED=0
  note "non riesco a contare le PR mergiate: livello BASE"
fi

if [ "$MERGED" -ge 10 ]; then
  LEVEL="TRUSTED"
elif [ "$MERGED" -ge 1 ]; then
  LEVEL="KNOWN"
else
  LEVEL="BASE"
fi

# The label is the manual override, for anyone whose count has not caught up.
LABELS=$(gh pr view "$PR" --repo "$REPO" --json labels --jq '.labels[].name' 2>/dev/null || true)
if printf '%s\n' "$LABELS" | grep -Fxq -- "$TRUSTED_LABEL"; then
  LEVEL="TRUSTED"
  FORCED="yes"
fi

if [ "$MERGED" = "1" ]; then
  COUNT_TEXT="1 PR mergiata"
else
  COUNT_TEXT="$MERGED PR mergiate"
fi
LEVEL_LINE="autore @$AUTHOR — livello $LEVEL ($COUNT_TEXT"
if [ "$FORCED" = "yes" ]; then
  LEVEL_LINE="$LEVEL_LINE, label $TRUSTED_LABEL"
fi
LEVEL_LINE="$LEVEL_LINE)"

# A draft and a dependency bot get a note and nothing else: no checks, no
# merge, no label, so nobody is told a draft was reviewed.
note_only() {
  ROWS=()
  FAILS=()
  skip "all" "$1"
  comment "$1"
  note "$1"
  exit 0
}

if [ "$DRAFT" = "true" ]; then
  note_only "draft, non controllo"
fi

case "$AUTHOR" in
  "dependabot[bot]"|"renovate[bot]")
    note_only "PR di $AUTHOR, la gestiamo a mano"
    ;;
esac

# The head and the base of the pull request, so the diff is the pull request
# itself and not whatever the merge ref happened to contain.
git fetch --no-tags --quiet origin "+refs/heads/${BASE_BRANCH}:refs/remotes/msoa-bot/base" \
  || die "non riesco a scaricare $BASE_BRANCH"
git fetch --no-tags --quiet origin "+refs/pull/${PR}/head:refs/remotes/msoa-bot/head" \
  || die "non riesco a scaricare la testa della PR"
BASE=refs/remotes/msoa-bot/base
HEAD=refs/remotes/msoa-bot/head

git worktree add --detach --quiet "$WORKTREE" "$HEAD" >/dev/null \
  || die "non riesco a estrarre la testa della PR"

TITLE=$(gh pr view "$PR" --repo "$REPO" --json title --jq .title)

# A new author gets the tighter budget; the others already know the rules.
if [ "$LEVEL" = "BASE" ]; then
  MAX_LINES=200
  MAX_FILES=20
else
  MAX_LINES=400
  MAX_FILES=40
fi

# --- Which files changed, and how much ---------------------------------------
declare -a PATHS=()
declare -A SEEN=()
declare -A STATUS=()
add_path() {
  local p=$1
  [ -n "$p" ] || return 0
  [ -n "${SEEN[$p]:-}" ] && return 0
  SEEN[$p]=1
  PATHS+=("$p")
}

# gh asks the API; git knows the whole diff, including the files the API stops
# listing past its page size. Both are used, and the union is what gets checked.
while IFS= read -r p; do
  add_path "$p"
done < <(gh pr view "$PR" --repo "$REPO" --json files --jq '.files[].path' 2>/dev/null || true)

while IFS=$'\t' read -r st p; do
  [ -n "${p:-}" ] || continue
  STATUS["$p"]=$st
  add_path "$p"
done < <(git diff --no-renames --name-status "$BASE...$HEAD" || true)

ADDED=0
DELETED=0
declare -A BINARY=()
while IFS=$'\t' read -r add del p; do
  [ -n "${p:-}" ] || continue
  if [ "$add" = "-" ] || [ "$del" = "-" ]; then
    BINARY["$p"]=1
    continue
  fi
  ADDED=$((ADDED + add))
  DELETED=$((DELETED + del))
done < <(git diff --no-renames --numstat "$BASE...$HEAD" || true)

FILE_COUNT=${#PATHS[@]}
TOTAL_LINES=$((ADDED + DELETED))
note "$FILE_COUNT file, $TOTAL_LINES righe cambiate, autore $AUTHOR ($LEVEL)"

# 1. size
if [ "$TOTAL_LINES" -gt "$MAX_LINES" ]; then
  fail "size" "$TOTAL_LINES righe cambiate, il massimo è $MAX_LINES"
elif [ "$FILE_COUNT" -gt "$MAX_FILES" ]; then
  fail "size" "$FILE_COUNT file, il massimo è $MAX_FILES"
else
  pass "size" "$TOTAL_LINES righe cambiate in $FILE_COUNT file (massimo $MAX_LINES/$MAX_FILES)"
fi

# 2. description, which a new author has to give and the others have shown
if [ "$LEVEL" = "BASE" ]; then
  BODY=$(gh pr view "$PR" --repo "$REPO" --json body --jq .body 2>/dev/null || true)
  BODY_CHARS=$(printf '%s' "$BODY" | tr -d '[:space:]' | wc -c | tr -d ' ')
  if [ "${BODY_CHARS:-0}" -lt 20 ]; then
    fail "description" "descrizione: la PR non spiega cosa cambia"
  else
    pass "description" "$BODY_CHARS caratteri di descrizione"
  fi
fi

# 3. paths
allowed_path() {
  case "$1" in
    docs/*|lib/*|bin/*|data/*|win/*|tests/*|tools/*|packaging/*|.github/*) return 0 ;;
    README*|LICENSE|setup.sh|setup.ps1|setup.bat|install.sh|install.ps1|uninstall.sh) return 0 ;;
  esac
  return 1
}

OUTSIDE=()
for p in "${PATHS[@]}"; do
  allowed_path "$p" || OUTSIDE+=("$p")
done
if [ ${#OUTSIDE[@]} -gt 0 ]; then
  fail "paths" "fuori dalle cartelle ammesse: ${OUTSIDE[*]}"
else
  pass "paths" "$FILE_COUNT file, tutti in cartelle ammesse"
fi

# 4. workflows, which is how a pull request would otherwise grant itself power.
# TRUSTED skips it: that author has had ten merges reviewed already.
WORKFLOW_FILES=()
if [ "$LEVEL" = "TRUSTED" ]; then
  skip "workflow" "livello TRUSTED"
else
  for p in "${PATHS[@]}"; do
    case "$p" in
      .github/workflows/*) WORKFLOW_FILES+=("$p") ;;
    esac
  done
  if [ ${#WORKFLOW_FILES[@]} -gt 0 ] && [ "$AUTHOR" != "$TRUSTED_AUTHOR" ]; then
    fail "workflow" "tocca ${WORKFLOW_FILES[*]} e l'autore non è $TRUSTED_AUTHOR"
  elif [ ${#WORKFLOW_FILES[@]} -gt 0 ]; then
    pass "workflow" "tocca ${WORKFLOW_FILES[*]}, consentito a $AUTHOR"
  else
    pass "workflow" "nessun file in .github/workflows/"
  fi
fi

# 5. binaries: nothing added over 1 MB, nothing binary
BIG=()
BIN=()
if [ "$LEVEL" = "TRUSTED" ]; then
  skip "binaries" "livello TRUSTED"
else
  for p in "${PATHS[@]}"; do
    file="$WORKTREE/$p"
    [ -f "$file" ] || continue
    if [ -n "${BINARY[$p]:-}" ]; then
      BIN+=("$p")
      continue
    fi
    mime=$(file --mime -b "$file" 2>/dev/null || true)
    case "$mime" in
      *charset=binary*) BIN+=("$p") ;;
    esac
    if [ "${STATUS[$p]:-}" = "A" ]; then
      size=$(stat -c%s "$file" 2>/dev/null || echo 0)
      [ "$size" -gt "$MAX_BYTES" ] && BIG+=("$p ($size byte)")
    fi
  done
  if [ ${#BIN[@]} -gt 0 ]; then
    fail "binaries" "file binari: ${BIN[*]}"
  elif [ ${#BIG[@]} -gt 0 ]; then
    fail "binaries" "file aggiunti oltre 1 MB: ${BIG[*]}"
  else
    pass "binaries" "nessun file binario, niente oltre 1 MB"
  fi
fi

# 6. secrets in the added lines. The fragments are split on purpose: a single
# literal would make the bot reject any change to this very file.
SECRET_LABELS=(private-key github-token fine-grained-pat slack-token aws-key openai-key)
SECRET_PATTERNS=(
  '-----BEGIN .*PRIVATE'' KEY'
  'gh''p_[A-Za-z0-9]{16,}'
  'github_''pat_[A-Za-z0-9_]{16,}'
  'xox''[baprs]-[A-Za-z0-9-]{10,}'
  'AK''IA[0-9A-Z]{16}'
  'sk-''[A-Za-z0-9]{20,}'
)

git diff -U0 --no-color --no-ext-diff --no-renames "$BASE...$HEAD" | awk '
  /^diff --git / { path = ""; next }
  /^\+\+\+ / {
    path = substr($0, 5)
    sub(/^b\//, "", path)
    if (path == "/dev/null") path = ""
    next
  }
  /^@@ / {
    if (match($0, /\+[0-9]+/)) { n = substr($0, RSTART + 1, RLENGTH - 1) + 0 }
    next
  }
  /^\+/ && path != "" { printf "%s\t%d\t%s\n", path, n, substr($0, 2); n++; next }
' > "$TMP/added.tsv" || true

HITS=()
i=0
for pattern in "${SECRET_PATTERNS[@]}"; do
  while IFS= read -r hit; do
    [ -n "$hit" ] && HITS+=("$hit (${SECRET_LABELS[$i]})")
  done < <(grep -E -- "$pattern" "$TMP/added.tsv" 2>/dev/null \
    | awk -F'\t' '{ printf "%s:%s\n", $1, $2 }' | sort -u | head -5 || true)
  i=$((i + 1))
done
# The value is never printed: the file and the line are enough to go and look.
if [ ${#HITS[@]} -gt 0 ]; then
  fail "secrets" "possibili segreti in: ${HITS[*]}"
else
  pass "secrets" "nessun pattern di segreto nelle righe aggiunte"
fi

# 7. syntax of everything that has one. pyyaml is installed up front when the
# pull request touches a YAML file, so the check below is the only one that runs.
YAML_SEEN=0
for p in "${PATHS[@]}"; do
  case "$p" in
    *.yml|*.yaml) YAML_SEEN=1 ;;
  esac
done
if [ "$YAML_SEEN" = 1 ]; then
  python3 -m pip install --quiet pyyaml >/dev/null 2>&1 || note "pyyaml non installabile"
fi

SYNTAX_BAD=()
CHECKED=0
C_SKIPPED=0
for p in "${PATHS[@]}"; do
  file="$WORKTREE/$p"
  [ -f "$file" ] || continue
  ok=1
  case "$p" in
    bin/msoa)
      sh -n "$file" || ok=0
      bash -n "$file" || ok=0
      CHECKED=$((CHECKED + 1))
      ;;
    *.sh)
      bash -n "$file" || ok=0
      CHECKED=$((CHECKED + 1))
      ;;
    *.py)
      python3 -m py_compile "$file" || ok=0
      CHECKED=$((CHECKED + 1))
      ;;
    *.json)
      python3 -c 'import json,sys;json.load(open(sys.argv[1]))' "$file" || ok=0
      CHECKED=$((CHECKED + 1))
      ;;
    *.yml|*.yaml)
      python3 -c 'import yaml,sys;yaml.safe_load(open(sys.argv[1]))' "$file" || ok=0
      CHECKED=$((CHECKED + 1))
      ;;
    *.c)
      # There is no Windows compiler here, so the C stays unchecked on purpose.
      C_SKIPPED=$((C_SKIPPED + 1))
      ;;
  esac
  [ "$ok" = 1 ] || SYNTAX_BAD+=("$p")
done

if [ ${#SYNTAX_BAD[@]} -gt 0 ]; then
  fail "syntax" "non passano: ${SYNTAX_BAD[*]}"
else
  detail="$CHECKED file controllati"
  [ "$C_SKIPPED" -gt 0 ] && detail="$detail, $C_SKIPPED .c saltati"
  pass "syntax" "$detail"
fi

# 8. shellcheck, with the strictness the level deserves. bin/msoa is a shell
# script too, just one without the extension.
SHELL_FILES=()
if [ "$LEVEL" = "TRUSTED" ]; then
  skip "shellcheck" "livello TRUSTED"
else
  for p in "${PATHS[@]}"; do
    case "$p" in
      *.sh|bin/msoa)
        [ -f "$WORKTREE/$p" ] && SHELL_FILES+=("$p")
        ;;
    esac
  done

  if [ "$LEVEL" = "BASE" ]; then
    SC_SEVERITY="warning"
  else
    SC_SEVERITY="error"
  fi

  if ! command -v shellcheck >/dev/null 2>&1; then
    skip "shellcheck" "shellcheck non è installato su questo runner"
  elif [ ${#SHELL_FILES[@]} -eq 0 ]; then
    pass "shellcheck" "nessuno script shell cambiato"
  else
    SC_BAD=()
    for p in "${SHELL_FILES[@]}"; do
      shellcheck -S "$SC_SEVERITY" "$WORKTREE/$p" || SC_BAD+=("$p")
    done
    if [ ${#SC_BAD[@]} -gt 0 ]; then
      fail "shellcheck" "errori (-S $SC_SEVERITY) in: ${SC_BAD[*]}"
    else
      pass "shellcheck" "${SHELL_FILES[*]} (-S $SC_SEVERITY)"
    fi
  fi
fi

# 9. the AI reviewer: one score over the whole diff, from the weights in
# data/ai/review-weights.tsv. A missing or broken reviewer is a skip, never a
# failure: the bot works exactly as before without it.
if [ ! -f lib/msoa/ai/review.py ] || [ ! -f data/ai/review-weights.tsv ]; then
  skip "ai" "revisore non disponibile"
elif REVIEW_JSON=$(python3 lib/msoa/ai/review.py --base "$BASE" --head "$HEAD" \
       --weights data/ai/review-weights.tsv --json 2>/dev/null) \
     && AI_FIELDS=$(printf '%s' "$REVIEW_JSON" | python3 -c '
import json
import sys

data = json.load(sys.stdin)
signals = ", ".join(s["name"] for s in data.get("signals") or [])
print(data["verdict"])
print("%.2f" % float(data["score"]))
print(signals)
print(data.get("reason") or "")' 2>/dev/null); then
  AI_VERDICT=$(printf '%s\n' "$AI_FIELDS" | sed -n 1p)
  AI_SCORE=$(printf '%s\n' "$AI_FIELDS" | sed -n 2p)
  AI_SIGNALS=$(printf '%s\n' "$AI_FIELDS" | sed -n 3p)
  AI_REASON=$(printf '%s\n' "$AI_FIELDS" | sed -n 4p)
  [ -n "$AI_SIGNALS" ] || AI_SIGNALS="nessun segnale"
  # The reviewer explains a verdict its risk floor decided ("docs only, but it
  # pipes a download into a shell: risk, not style"): the row says so after the
  # signals, and only when there is something to say.
  AI_ROW="rischio $AI_SCORE ($AI_SIGNALS)"
  if [ -n "$AI_REASON" ]; then
    AI_ROW="$AI_ROW - $AI_REASON"
  fi
  case "$AI_VERDICT" in
    low)
      pass "ai" "$AI_ROW"
      ;;
    warn)
      warn "ai" "$AI_ROW"
      if [ -n "${COMMENT_FOOTER:-}" ]; then
        COMMENT_FOOTER="$COMMENT_FOOTER; attenzione: il revisore segnala $AI_SIGNALS"
      else
        COMMENT_FOOTER="attenzione: il revisore segnala $AI_SIGNALS"
      fi
      if [ -n "$AI_REASON" ]; then
        COMMENT_FOOTER="$COMMENT_FOOTER; $AI_REASON"
      fi
      ;;
    high)
      fail "ai" "$AI_ROW"
      ;;
    *)
      skip "ai" "revisore non disponibile"
      ;;
  esac
else
  skip "ai" "revisore non disponibile"
fi

# --- The verdict --------------------------------------------------------------
# A trusted author who broke a check loses the reputation: their next pull
# request starts again from BASE. state.json is written through the API, so the
# commit lands on main and not on the pull request's own branch.
reset_reputation() {
  local stamp sha
  stamp=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  python3 - "$STATE_FILE" "$AUTHOR" "$stamp" <<'PY'
import json
import sys

path, login, stamp = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    state = json.load(open(path, encoding='utf-8'))
except Exception:
    state = {}
resets = state.get('resets') if isinstance(state, dict) else None
if not isinstance(resets, dict):
    resets = {}
resets[login] = stamp
out = {'version': int(state.get('version', 1)) if isinstance(state, dict) else 1,
       'resets': resets}
with open(path, 'w', encoding='utf-8') as handle:
    handle.write(json.dumps(out, separators=(', ', ': ')) + '\n')
PY
  sha=$(gh api "repos/$REPO/contents/.github/msoa-bot/state.json" --jq .sha 2>/dev/null || true)
  if [ -n "$sha" ]; then
    gh api -X PUT "repos/$REPO/contents/.github/msoa-bot/state.json" \
      -f message="MSoA-Bot: azzera la reputazione di $AUTHOR" \
      -f content="$(base64 -w0 "$STATE_FILE")" -f sha="$sha" -f branch=main >/dev/null
  else
    gh api -X PUT "repos/$REPO/contents/.github/msoa-bot/state.json" \
      -f message="MSoA-Bot: azzera la reputazione di $AUTHOR" \
      -f content="$(base64 -w0 "$STATE_FILE")" -f branch=main >/dev/null
  fi
}

if [ ${#FAILS[@]} -gt 0 ]; then
  gh pr edit "$PR" --repo "$REPO" --add-label "$REJECT_LABEL" >/dev/null 2>&1 \
    || note "label $REJECT_LABEL non aggiunta (forse non esiste ancora)"
  RESET_NOTE=""
  if [ "$LEVEL" = "TRUSTED" ]; then
    if reset_reputation; then
      RESET_NOTE="reputazione azzerata: la prossima PR di @$AUTHOR riparte da BASE"
      note "reputazione di $AUTHOR azzerata"
    else
      RESET_NOTE="reputazione non azzerata: non sono riuscito a scrivere state.json"
      note "state.json non aggiornato"
    fi
  fi
  comment "Controlli non superati: la PR resta aperta, correggi e aggiorna il branch." "$RESET_NOTE"
  note "respinata con la label $REJECT_LABEL"
  exit 0
fi

# Who may be merged without a human: the maintainer always, a known or trusted
# author yes, a first-time author only with the label (which reads as TRUSTED).
CAN_MERGE=0
if [ "$AUTHOR" = "$TRUSTED_AUTHOR" ]; then
  CAN_MERGE=1
elif [ "$LEVEL" = "KNOWN" ] || [ "$LEVEL" = "TRUSTED" ]; then
  CAN_MERGE=1
fi

if [ "$CAN_MERGE" != 1 ]; then
  comment "tutto verde, aspetta un maintainer o la label $TRUSTED_LABEL"
  note "verde ma livello BASE: nessun merge"
  exit 0
fi

if ! gh pr merge "$PR" --repo "$REPO" --squash --subject "$TITLE" >/dev/null; then
  ROWS+=("| merge | FAIL | squash merge rifiutato (branch protection o conflitto) |")
  comment "Controlli verdi ma il merge non è riuscito: serve un maintainer."
  exit 1
fi

if [ -n "$HEAD_BRANCH" ] && gh api --silent -X DELETE "repos/$REPO/git/refs/heads/$HEAD_BRANCH" >/dev/null 2>&1; then
  note "branch $HEAD_BRANCH cancellato"
else
  note "branch $HEAD_BRANCH non cancellato (fork o già sparito)"
fi

ROWS+=("| merge | PASS | squash di $PR con il titolo della PR |")
comment "mergiata da MSoA-Bot."
note "mergiata"
