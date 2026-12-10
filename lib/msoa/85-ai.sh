# shellcheck shell=bash
#
# MSoA-0.5B — the optimiser that reads a request instead of a flag.
#
# "msoa ottimizza build/" is the whole interface. The assistant recognises the
# verb, profiles the payload, asks its distilled model which plan wins for the
# objective it heard, runs that plan, verifies the archive and reports what it
# threw away. When the payload is something the model has never seen, it can go
# and read how to do it (`--web`), using curl and saving what it learned.
#
# Nothing here needs a runtime beyond bash 3.2, awk, perl, zip and (for the web)
# curl: the network of the model is scored by lib/msoa/ai/score.awk.

MSOAg_AI_CODE="$MSOAg_ROOT/lib/msoa/ai"
MSOAg_AI_DATA="$MSOAg_ROOT/data/ai"
MSOAg_AI_MODEL="${MSOAg_AI_MODEL:-$MSOAg_AI_DATA/student.tsv}"

msoa_ai_state() {
  local d="$MSOAg_STATE_DIR/ai"
  mkdir -p "$d/knowledge" 2>/dev/null || true
  printf '%s\n' "$d"
}

msoa_ai_lower() { printf '%s' "$*" | tr '[:upper:]' '[:lower:]'; }

# The model card in the header, not a number hardcoded in this file.
msoa_ai_model_params() {
  sed -n 's/^# .*, \([0-9][0-9]*\) parameters.*/\1/p' "$MSOAg_AI_MODEL" 2>/dev/null | head -1
}

msoa_ai_model_dims() {
  local dims
  dims=$(sed -n 's/^DIMS[[:space:]]*//p' "$MSOAg_AI_MODEL" 2>/dev/null |
    head -1 | tr '\t' ' ')
  if [ -n "$dims" ]; then
    printf '%s\n' "$dims" | awk '{ for (i = 1; i <= NF; i++) printf "%s%s", (i > 1 ? " -> " : ""), $i }'
  else
    printf 'unknown shape\n'
  fi
}

# Where the pre-trained student is published. A file:// URL or a mirror works
# here too, which is how the tests exercise the download without a network.
MSOAg_AI_HF="${MSOAg_AI_HF:-https://huggingface.co/Ciao22/MSoA-0.5B/resolve/main}"

# msoa_ai_pull — replace the local student with the published one.
#
# The model is a public file under 20 KiB, so no token, no git and no LFS are
# involved: one curl, one shape check, one move. On any failure the current
# model is left exactly as it was, because a broken download must never take the
# optimiser down with it.
msoa_ai_pull() {
  local url tmp
  url="$MSOAg_AI_HF/student.tsv"
  msoa_have curl || {
    msoa_warn "curl is needed to download the model"
    return 1
  }
  tmp="$MSOAg_AI_MODEL.pull.$$"
  if ! curl -fsSL --retry 2 --connect-timeout 10 --max-time 60 -A "msoa-ai" \
    "$url" -o "$tmp"; then
    rm -f "$tmp"
    msoa_warn "could not download $url"
    return 1
  fi
  # Shape and finiteness, the same two promises tests/ai.sh makes: 30 inputs,
  # one output, and every number parseable (a nan scores every plan the same).
  if ! awk -F'\t' '
      $1 == "DIMS" { seen = 1; if ($2 != 30 || $5 != 1) bad = 1 }
      $1 ~ /^[WB][0-9]+$/ { if ($NF !~ /^-?[0-9]+(\.[0-9]+)?([eE][-+]?[0-9]+)?$/) bad = 1 }
      END { exit (seen && !bad) ? 0 : 1 }' "$tmp"; then
    rm -f "$tmp"
    msoa_warn "$url is not an MSoA-0.5B student; keeping the current model"
    return 1
  fi
  # Back up only what this is about to replace: a fresh install downloading the
  # same bytes should not leave a .bak behind next to it.
  if cmp -s "$tmp" "$MSOAg_AI_MODEL" 2>/dev/null; then
    mv "$tmp" "$MSOAg_AI_MODEL" || {
      rm -f "$tmp"
      return 1
    }
    msoa_ok "model: $(msoa_ai_model_params) parameters, $(msoa_ai_model_dims) (up to date)"
    return 0
  fi
  cp "$MSOAg_AI_MODEL" "$MSOAg_AI_MODEL.bak" 2>/dev/null || true
  mv "$tmp" "$MSOAg_AI_MODEL" || {
    rm -f "$tmp"
    return 1
  }
  msoa_ok "model: $(msoa_ai_model_params) parameters, $(msoa_ai_model_dims) (replaced; previous kept as student.tsv.bak)"
}

# ---------------------------------------------------------------------------
# activation: does this sentence ask for an optimisation?
# ---------------------------------------------------------------------------

msoa_ai_is_request() { # <words...>
  local t
  t=$(msoa_ai_lower "$*")
  case "$t" in
    *ottimizz* | *ottimis* | *optimis* | *optimiz* | *comprim* | *compress* | \
      *alleggerisc* | *snellisc* | *riduc* | *shrink* | *slim* | *velocizza* | \
      *"speed up"* | *"make it smaller"* | *"use less"*) return 0 ;;
  esac
  return 1
}

msoa_ai_goal_from_text() { # <words...> -> size|speed|balanced
  local t
  t=$(msoa_ai_lower "$*")
  case "$t" in
    *veloc* | *speed* | *fast* | *"si apre"* | *launch* | *latency* | *cpu*) echo speed ;;
    *piccol* | *small* | *size* | *spazio* | *space* | *disk* | *disco* | \
      *comprim* | *compress* | *mb* | *gb*) echo size ;;
    *) echo balanced ;;
  esac
}

# ---------------------------------------------------------------------------
# profiling the payload
# ---------------------------------------------------------------------------

msoa_ai_kind() { # <path> -> dir|zip|dmg|iso|exe|app|file
  local t="$1" n
  if [ -d "$t" ]; then
    case "$(msoa_ai_lower "$t")" in
      *.app) echo app ;;
      *) echo dir ;;
    esac
    return 0
  fi
  n=$(msoa_ai_lower "$(basename "$t")")
  case "$n" in
    *.zip) echo zip ;;
    *.dmg) echo dmg ;;
    *.iso) echo iso ;;
    *.exe) echo exe ;;
    *.msix) echo exe ;;
    *.app) echo app ;;
    *) echo file ;;
  esac
}

msoa_ai_entries() { # <path>
  if [ -d "$1" ]; then
    find "$1" -type f 2>/dev/null | wc -l | tr -d ' '
  else
    printf '1\n'
  fi
}

msoa_ai_bytes() { # <path> — apparent size, no block rounding
  if [ -d "$1" ]; then
    # du -sk rounds every file up to a 4 KiB block, which made the same tree 20%
    # bigger here than on Windows (and than the training data). The feature is
    # the sum of the file sizes, so the sum is what this reports.
    find "$1" -type f -print0 2>/dev/null |
      perl -0ne 'chomp; $s += -s $_ if -f $_; END { printf "%d\n", $s + 0 }'
  else
    wc -c <"$1" 2>/dev/null | tr -d ' '
  fi
}

# msoa_ai_chunks <file> <windows> <bytes> — evenly spaced windows, not the head.
# A half-text/half-random payload looks compressible if you only read its first
# 64 KiB, which is exactly the wrong input for a compression decision.
msoa_ai_chunks() {
  perl -e '
    my ($f, $n, $c) = @ARGV;
    my $s = -s $f or exit 0;
    open(my $h, "<", $f) or exit 0;
    binmode $h;
    if ($s <= $n * $c) { local $/; print <$h>; exit 0 }
    for my $i (0 .. $n - 1) {
      my $off = ($n == 1) ? int(($s - $c) / 2) : int(($s - $c) * $i / ($n - 1));
      seek($h, $off, 0);
      read($h, my $b, $c);
      print $b;
    }
  ' "$1" "$2" "$3"
}

# msoa_ai_sample <path> <file> — up to 64 KiB that represent the payload.
msoa_ai_sample() {
  local t="$1" out="$2" f n step
  : >"$out"
  if [ ! -d "$t" ]; then
    msoa_ai_chunks "$t" 16 4096 >>"$out" 2>/dev/null || true
    head -c 65536 "$out" >"$out.cut" 2>/dev/null && mv "$out.cut" "$out"
    return 0
  fi
  n=$(find "$t" -type f 2>/dev/null | wc -l | tr -d ' ')
  step=1
  [ "$n" -gt 16 ] && step=$((n / 16))
  # Sorted, because the Windows sampler sorts too: the same tree has to
  # produce the same 16 files on both builds, or the model sees different
  # features for the same payload.
  find "$t" -type f 2>/dev/null | LC_ALL=C sort | awk -v step="$step" '(NR - 1) % step == 0' | head -16 |
    while IFS= read -r f; do
      msoa_ai_chunks "$f" 1 4096 2>/dev/null
    done >"$out"
  head -c 65536 "$out" >"$out.cut" 2>/dev/null && mv "$out.cut" "$out"
}

msoa_ai_text_ratio() { # <sample-file>
  local total nonprint
  total=$(wc -c <"$1" | tr -d ' ')
  nonprint=$(LC_ALL=C tr -d '\011\012\015\040-\176' <"$1" | wc -c | tr -d ' ')
  awk -v t="$total" -v n="$nonprint" 'BEGIN {
    if (t + 0 <= 0) { print "0.5000"; exit }
    printf "%.4f\n", 1 - (n / t)
  }'
}

msoa_ai_gzip_ratio() { # <sample-file> — 1.0 means "already compressed"
  local total packed
  total=$(wc -c <"$1" | tr -d ' ')
  packed=$(gzip -9 -c "$1" 2>/dev/null | wc -c | tr -d ' ')
  awk -v t="$total" -v p="$packed" 'BEGIN {
    if (t + 0 <= 0) { print "0.5000"; exit }
    r = p / t
    if (r > 1) r = 1
    printf "%.4f\n", r
  }'
}

msoa_ai_cores() {
  local n
  n=$(getconf _NPROCESSORS_ONLN 2>/dev/null || true)
  [ -n "$n" ] || n=$(sysctl -n hw.ncpu 2>/dev/null || true)
  case "$n" in '' | 0) n=1 ;; esac
  printf '%s\n' "$n"
}

# msoa_ai_profile <path> — the feature row, one "key value" per line.
msoa_ai_profile() {
  local t="$1" tmp kind
  tmp=$(msoa_tmpdir)
  kind=$(msoa_ai_kind "$t")
  msoa_ai_sample "$t" "$tmp/sample"
  printf 'kind %s\n' "$kind"
  printf 'bytes %s\n' "$(msoa_ai_bytes "$t")"
  printf 'entries %s\n' "$(msoa_ai_entries "$t")"
  printf 'text_ratio %s\n' "$(msoa_ai_text_ratio "$tmp/sample")"
  printf 'gzip_ratio %s\n' "$(msoa_ai_gzip_ratio "$tmp/sample")"
  printf 'cores %s\n' "$(msoa_ai_cores)"
}

# ---------------------------------------------------------------------------
# candidate plans
# ---------------------------------------------------------------------------

msoa_ai_bzip2_supported() {
  local flag tmp
  flag="$(msoa_ai_state)/bzip2.supported"
  if [ -r "$flag" ]; then
    [ "$(cat "$flag")" = "1" ]
    return $?
  fi
  tmp=$(msoa_tmpdir)
  printf 'probe\n' >"$tmp/probe.txt"
  if ( cd "$tmp" && zip -q -X -Z bzip2 probe.zip probe.txt >/dev/null 2>&1 ); then
    printf '1\n' >"$flag" 2>/dev/null || true
    return 0
  fi
  printf '0\n' >"$flag" 2>/dev/null || true
  return 1
}

msoa_ai_plans() { # "level method" per line
  printf '0 store\n1 deflate\n6 deflate\n9 deflate\n'
  msoa_ai_bzip2_supported && printf '9 bzip2\n'
  return 0
}

# msoa_ai_rank <profile-file> — every candidate with its score, best first.
msoa_ai_rank() {
  local prof="$1" model="$2"
  {
    cat "$prof"
    msoa_ai_plans | awk '{ print "plan " $1 " " $2 }'
  } | awk -v model="$model" -f "$MSOAg_AI_CODE/score.awk" | sort -rn
}

# ---------------------------------------------------------------------------
# running a plan
# ---------------------------------------------------------------------------

msoa_ai_now_ms() { perl -MTime::HiRes=time -e 'printf "%.0f\n", time * 1000'; }

# msoa_ai_build <target> <kind> <level> <method> <out.zip> [strip]
# Prints "bytes ms". Fails when zip fails or the archive is not readable.
msoa_ai_build() {
  local target="$1" kind="$2" level="$3" method="$4" out="$5" strip="${6:-0}"
  local start end size base dir
  start=$(msoa_ai_now_ms)
  if [ "$kind" = "dir" ]; then
    # A tree takes the level too. Without the flag zip compresses at its
    # default (-6), so "store" used to hand back a compressed archive while the
    # report said store — the benchmark found it, tests/ai.sh now pins it.
    local -a zip_args
    zip_args=(-q -X)
    if [ "$method" = "bzip2" ]; then
      zip_args=("${zip_args[@]}" -Z bzip2 -9)
    else
      zip_args=("${zip_args[@]}" "-$level")
    fi
    zip_args=("${zip_args[@]}" -r "$out" .)
    if [ "$strip" = "1" ]; then
      # -x takes the rest of the command line as patterns, so it comes last.
      zip_args=("${zip_args[@]}" -x '*.DS_Store' -x '__MACOSX/*')
    fi
    ( cd "$target" && zip "${zip_args[@]}" ) >/dev/null 2>&1 || return 1
  else
    base=$(basename "$target")
    dir=$(dirname "$target")
    if [ "$method" = "bzip2" ]; then
      ( cd "$dir" && zip -q -X -Z bzip2 -9 "$out" "$base" ) >/dev/null 2>&1 || return 1
    else
      ( cd "$dir" && zip -q -X "-$level" "$out" "$base" ) >/dev/null 2>&1 || return 1
    fi
  fi
  end=$(msoa_ai_now_ms)
  [ -s "$out" ] || return 1
  unzip -tq "$out" >/dev/null 2>&1 || return 1
  size=$(wc -c <"$out" | tr -d ' ')
  printf '%s %s\n' "$size" "$((end - start))"
}

msoa_ai_human() { # <bytes>
  awk -v b="$1" 'BEGIN {
    split("B KB MB GB TB", u, " "); i = 1
    while (b >= 1024 && i < 5) { b = b / 1024; i++ }
    printf (i == 1 ? "%d %s" : "%.1f %s"), b, u[i]
  }'
}

# ---------------------------------------------------------------------------
# learning from the web, through curl
# ---------------------------------------------------------------------------

msoa_ai_urlencode() {
  perl -e 'my $s = shift; $s =~ s/([^A-Za-z0-9_.~-])/sprintf("%%%02X", ord($1))/ge; print $s' "$1"
}

# msoa_ai_search <query> <out.html> — DuckDuckGo HTML first, lite, then Wikipedia.
msoa_ai_search() {
  local q="$1" out="$2" enc ttl
  enc=$(msoa_ai_urlencode "$q")
  # A search answer for a library name does not change from one minute to the
  # next, so it goes through the shared cache with a longer life than a table:
  # a repeat lookup, or a second app that needs the same library, costs no
  # request at all. MSOA_SEARCH_TTL tunes it, 0 turns the cache off.
  ttl=$(msoa_net_number "${MSOA_SEARCH_TTL:-86400}" 86400)
  if msoa_net_cached "https://html.duckduckgo.com/html/?q=$enc" "$out" "$ttl"; then
    return 0
  fi
  if msoa_net_get "https://lite.duckduckgo.com/lite/?q=$enc" "$out"; then
    return 0
  fi
  msoa_net_get "https://en.wikipedia.org/w/api.php?action=opensearch&format=json&limit=5&search=$enc" "$out"
}

# msoa_ai_parse_results <html> — "title<TAB>url" per result.
msoa_ai_parse_results() {
  perl -0777 -ne '
    my @hits;
      # The HTML endpoint, the lite endpoint and a plain page all mark results
    # differently; collect every variant, then dedupe by URL.
    while (/<a[^>]*class="[^"]*result__a[^"]*"[^>]*href="([^"]+)"[^>]*>(.*?)<\/a>/gsi) {
      push @hits, [$1, $2];
    }
    while (/<a[^>]*class="result-link"[^>]*href="([^"]+)"[^>]*>(.*?)<\/a>/gsi) {
      push @hits, [$1, $2];
    }
    if (!@hits) {
      while (/<a[^>]*rel="nofollow"[^>]*href="(https?:\/\/[^"]+)"[^>]*>(.*?)<\/a>/gsi) {
        push @hits, [$1, $2];
      }
    }
    my %seen;
    for my $h (@hits) {
      my ($url, $title) = @$h;
      if ($url =~ /[?&]uddg=([^&]+)/) {
        $url = $1;
        $url =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/ge;
      }
      $url =~ s/^\/\//https:\/\//;
      $title =~ s/<[^>]+>//g;
      $title =~ s/&amp;/&/g; $title =~ s/&quot;/"/g; $title =~ s/&#39;/'"'"'/g;
      $title =~ s/&lt;/</g;    $title =~ s/&gt;/>/g; $title =~ s/&nbsp;/ /g;
      $title =~ s/\s+/ /g;
      next unless $url =~ /^https?:\/\//;
      next if $seen{$url}++;
      print "$title\t$url\n";
    }
  ' "$1" | head -8
}

# msoa_ai_notebook <query> — search, save what was found, print the note path.
msoa_ai_notebook() {
  local q="$1" fetch="${2:-0}" state tmp slug note url title
  state=$(msoa_ai_state)
  slug=$(printf '%s' "$q" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9\n' '-')
  slug=$(printf '%s' "$slug" | sed -e 's/--*/-/g' -e 's/^-//' -e 's/-$//' | cut -c1-60)
  [ -n "$slug" ] || slug="note-$(date +%s)"
  note="$state/knowledge/$slug.md"
  tmp=$(msoa_tmpdir)

  if ! msoa_ai_search "$q" "$tmp/search.html"; then
    msoa_warn "no answer from the web: ${MSOAg_NET_ERROR:-offline}"
    msoa_note "the optimiser keeps working from the built-in recipes (data/ai/recipes.tsv)"
    return 1
  fi

  msoa_ai_parse_results "$tmp/search.html" >"$tmp/results"
  if [ ! -s "$tmp/results" ]; then
    msoa_warn "the search page had no parseable result"
    return 1
  fi

  {
    printf '# %s\n\n' "$q"
    printf 'Learned: %s\n\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || date)"
    printf 'Sources:\n'
    while IFS=$'\t' read -r title url; do
      printf -- '- [%s](%s)\n' "$title" "$url"
    done <"$tmp/results"
    if [ "$fetch" = "1" ]; then
      url=$(head -1 "$tmp/results" | cut -f2)
      if msoa_net_get "$url" "$tmp/page.html"; then
        printf '\n## From %s\n\n' "$url"
        perl -0777 -pe 's/<script.*?<\/script>//gsi; s/<style.*?<\/style>//gsi;
          s/<[^>]+>/ /g; s/&amp;/&/g; s/&lt;/</g; s/&gt;/>/g; s/&quot;/"/g;
          s/&#39;/'"'"'/g; s/[ \t]+/ /g; s/\n\s*\n+/\n\n/g' "$tmp/page.html" |
          head -120
        printf '\n'
      else
        printf '\n(could not fetch %s: %s)\n' "$url" "${MSOAg_NET_ERROR:-unknown}"
      fi
    fi
  } >"$note"

  msoa_ok "learned: $(wc -l <"$tmp/results" | tr -d ' ') sources"
  while IFS=$'\t' read -r title url; do
    printf '  %-14s %s\n' "web" "$title"
    printf '  %-14s %s\n' "" "$url"
  done <"$tmp/results"
  msoa_note "note saved: $note"
}

# ---------------------------------------------------------------------------
# the command
# ---------------------------------------------------------------------------

msoa_ai_recipe_note() { # <kind> — what the knowledge base knows about this kind
  local kind="$1" file="$MSOAg_AI_DATA/recipes.tsv" kw name platform lever command gain risk
  [ -r "$file" ] || return 0
  while IFS='|' read -r kw platform lever command gain risk; do
    case "$kw" in
      '#'* | '') continue ;;
    esac
    [ "$kw" = "$kind" ] || continue
    name=$(msoa_ai_lower "$platform")
    [ "$name" = "any" ] && platform="any"
    msoa_field "lever" "$lever"
    msoa_field "  how" "$command"
    msoa_field "  gain" "$gain"
    msoa_field "  risk" "$risk"
  done <"$file"
}

msoa_cmd_ai() {
  local goal="" dry=0 web=0 learn="" fetch=0 show_knowledge=0 as_json=0
  local out="" force=0 strip=0 do_train=0 do_pull=0 target="" words="" kind=""
  local prof="" ranked="" best_level="" best_method="" best_score=""
  local result="" bytes_before="" bytes_after="" ms="" outfile="" model_ok=1
  local web_notes="" tmp line

  while [ $# -gt 0 ]; do
    case "$1" in
      --goal)
        [ $# -ge 2 ] || msoa_die "ai: --goal needs a value (size, speed or balanced)"
        case "$2" in -*) msoa_die "ai: --goal needs a value, not an option" ;; esac
        goal="$2"; shift 2
        ;;
      --goal=*) goal="${1#*=}"; shift ;;
      -n | --dry-run) dry=1; shift ;;
      --web) web=1; shift ;;
      --fetch) fetch=1; shift ;;
      --train) do_train=1; shift ;;
      --pull) do_pull=1; shift ;;
      --learn | --research)
        [ $# -ge 2 ] || msoa_die "ai: --learn needs a question"
        case "$2" in -*) msoa_die "ai: --learn needs a value, not an option" ;; esac
        learn="$2"; shift 2
        ;;
      --learn=* | --research=*) learn="${1#*=}"; shift ;;
      -k | --knowledge) show_knowledge=1; shift ;;
      --json) as_json=1; shift ;;
      --strip-junk) strip=1; shift ;;
      -o | --output)
        [ $# -ge 2 ] || msoa_die "ai: --output needs a directory"
        case "$2" in -*) msoa_die "ai: --output needs a value, not an option" ;; esac
        out="$2"; shift 2
        ;;
      -o?*) out="${1#-o}"; shift ;;
      -f | --force) force=1; shift ;;
      -h | --help) msoa_cmd_help ai; return 0 ;;
      --) shift; continue ;;
      -*) msoa_die "ai: unknown option: $1 (see: msoa help ai)" ;;
      *)
        # A path is anything that exists; everything else is part of the
        # sentence, which is where the objective comes from.
        if [ -z "$target" ] && [ -e "$1" ]; then
          target="$1"
        else
          words="$words $1"
        fi
        shift
        ;;
    esac
  done

  # --json promises machine-readable output: the report moves to stderr and
  # only the record goes to stdout.
  if [ "$as_json" = "1" ]; then
    exec 3>&1 1>&2
  fi

  if [ "$do_pull" = "1" ]; then
    msoa_step "Downloading MSoA-0.5B from Hugging Face"
    msoa_ai_pull || msoa_die "the pre-trained model could not be fetched; the bundled copy still works"
    return 0
  fi

  if [ "$do_train" = "1" ]; then
    msoa_have python3 || msoa_die "training needs python3; the shipped model already works without it"
    msoa_step "Rebuilding the training set from measured compressions"
    ( cd "$MSOAg_ROOT" && python3 "$MSOAg_AI_CODE/dataset.py" ) || msoa_die "dataset build failed"
    msoa_step "Training the distilled student"
    ( cd "$MSOAg_ROOT" && python3 "$MSOAg_AI_CODE/train.py" ) || msoa_die "training did not reach the accuracy floor"
    msoa_ok "model updated: $MSOAg_AI_MODEL"
    return 0
  fi

  if [ "$show_knowledge" = "1" ]; then
    local dir
    dir="$(msoa_ai_state)/knowledge"
    msoa_step "MSoA-0.5B knowledge"
    if [ -z "$(ls -A "$dir" 2>/dev/null)" ]; then
      msoa_note "nothing learned yet: msoa ai --learn \"how to shrink a dmg\""
      return 0
    fi
    for line in "$dir"/*.md; do
      [ -r "$line" ] || continue
      printf '  %s\n' "$(basename "$line" .md)"
      sed -n '1p' "$line" | sed -e 's/^# //'
    done
    return 0
  fi

  if [ -n "$learn" ]; then
    msoa_step "Researching: $learn"
    if msoa_ai_notebook "$learn" "$fetch"; then
      return 0
    fi
    msoa_note "falling back to the built-in recipes"
    msoa_ai_recipe_note "${target:+$(msoa_ai_kind "$target")}"
    return 1
  fi

  if [ -z "$target" ]; then
    if [ -n "$words" ]; then
      msoa_die "ai: no path in \"$words\" (usage: msoa optimize <path>)"
    fi
    msoa_die "usage: msoa optimize <path> [--goal size|speed|balanced] [--dry-run] [--web]"
  fi
  [ -e "$target" ] || msoa_die "ai: no such file or directory: $target"

  [ -n "$goal" ] || goal=$(msoa_ai_goal_from_text "$words $target")
  case "$goal" in
    size | speed | balanced) ;;
    *) msoa_die "ai: --goal must be size, speed or balanced" ;;
  esac

  if [ ! -r "$MSOAg_AI_MODEL" ]; then
    msoa_warn "model missing ($MSOAg_AI_MODEL): using the default plan order"
    model_ok=0
  fi

  kind=$(msoa_ai_kind "$target")
  bytes_before=$(msoa_ai_bytes "$target")
  tmp=$(msoa_tmpdir)
  msoa_ai_profile "$target" >"$tmp/profile"
  printf 'goal %s\n' "$goal" >>"$tmp/profile"
  prof=$(cat "$tmp/profile")

  if [ "$model_ok" = "1" ]; then
    ranked=$(msoa_ai_rank "$tmp/profile" "$MSOAg_AI_MODEL")
  else
    ranked=$(msoa_ai_plans | awk '{ printf "0.000000\t%s\t%s\n", $1, $2 }')
  fi

  best_score=$(printf '%s\n' "$ranked" | head -1 | cut -f1)
  best_level=$(printf '%s\n' "$ranked" | head -1 | cut -f2)
  best_method=$(printf '%s\n' "$ranked" | head -1 | cut -f3)

  msoa_heading "MSoA-0.5B"
  msoa_field "target" "$target"
  msoa_field "payload" "$kind, $(msoa_ai_human "$bytes_before"), $(msoa_ai_entries "$target") files"
  msoa_field "objective" "$goal"
  msoa_field "profile" "text $(awk '$1 == "text_ratio" { print $2 }' "$tmp/profile") / gzip $(awk '$1 == "gzip_ratio" { print $2 }' "$tmp/profile") / cores $(awk '$1 == "cores" { print $2 }' "$tmp/profile")"
  if [ "$model_ok" = "1" ]; then
    msoa_field "model" "$(basename "$MSOAg_AI_MODEL"), $(msoa_ai_model_params) parameters, $(msoa_ai_model_dims)"
  else
    msoa_field "model" "none (rules only)"
  fi

  msoa_step "Candidate plans, best first"
  while IFS='	' read -r line level method; do
    [ -n "$line" ] || continue
    printf '  %8.4f  level %s %-7s\n' "$line" "$level" "$method"
  done <<EOF
$ranked
EOF

  if [ "$dry" = "1" ]; then
    msoa_note "dry run: would pack with level $best_level $best_method"
    msoa_ai_web_note "$web" "$kind" "$goal" "$target"
    if [ "$as_json" = "1" ]; then
      printf '{\n  "model": "msoa-0.5b",\n  "target": "%s",\n  "kind": "%s",\n' \
        "$(msoa_json_escape "$target")" "$kind" >&3
      printf '  "goal": "%s",\n  "plan": {"level": %s, "method": "%s"},\n' \
        "$(msoa_json_escape "$goal")" "$best_level" "$best_method" >&3
      printf '  "bytes_before": %s,\n  "dry_run": true\n}\n' "$bytes_before" >&3
    fi
    return 0
  fi

  outfile=$(msoa_ai_outfile "$target" "$out" "$force") || return 1
  msoa_step "Packing with the chosen plan"
  if ! result=$(msoa_ai_build "$target" "$kind" "$best_level" "$best_method" "$outfile" "$strip"); then
    msoa_warn "the chosen plan failed to produce a verifiable archive"
    case "$target" in
      *.zip | *.ZIP)
        msoa_note "an existing zip is already compressed: the plan that wins is usually store or level 1"
        ;;
    esac
    return 1
  fi
  bytes_after="${result%% *}"
  ms="${result##* }"

  msoa_ok "wrote $outfile"
  msoa_field "size" "$(msoa_ai_human "$bytes_after") (was $(msoa_ai_human "$bytes_before"))"
  msoa_field "time" "${ms} ms"
  msoa_field "verified" "unzip -t passed"
  if [ "$bytes_before" -gt 0 ]; then
    awk -v a="$bytes_before" -v b="$bytes_after" 'BEGIN {
      printf "  %-9s %d%% of the original\n", "ratio", (b * 100) / a
    }'
  fi

  msoa_ai_recipe_note "$kind"
  web_notes=$(msoa_ai_web_note "$web" "$kind" "$goal" "$target")
  [ -n "$web_notes" ] && printf '%s\n' "$web_notes"

  msoa_ai_save_plan "$target" "$kind" "$goal" "$bytes_before" \
    "$bytes_after" "$ms" "$best_level" "$best_method" "$outfile" "$ranked" "$as_json"
}

# msoa_ai_outfile <target> <dir> <force> — where the archive goes.
msoa_ai_outfile() {
  local target="$1" out="$2" force="$3" base dir name
  base=$(basename "$target")
  case "$base" in
    *.app) name="${base%.app}-optimized.zip" ;;
    *.zip | *.ZIP) name="${base%.*}-optimized.zip" ;;
    *) name="$base-optimized.zip" ;;
  esac
  if [ -z "$out" ]; then
    dir=$(mktemp -d "${TMPDIR:-/tmp}/msoa-ai-out.XXXXXX") || return 1
    MSOAg_CLEANUP_PATHS="$MSOAg_CLEANUP_PATHS$dir
"
    MSOAg_AI_LAST_OUT="$dir/$name"
    printf '%s\n' "$MSOAg_AI_LAST_OUT"
    return 0
  fi
  mkdir -p "$out" 2>/dev/null || msoa_die "ai: cannot create $out"
  if [ -e "$out/$name" ] && [ "$force" != "1" ]; then
    msoa_err "ai: $out/$name exists (use --force)"
    return 1
  fi
  MSOAg_AI_LAST_OUT="$out/$name"
  printf '%s\n' "$MSOAg_AI_LAST_OUT"
}

# msoa_ai_web_note <enabled> <kind> <goal> <target> — research only when asked.
msoa_ai_web_note() {
  local web="$1" kind="$2" goal="$3" target="$4" tmp
  [ "$web" = "1" ] || return 0
  tmp=$(msoa_tmpdir)
  msoa_step "Checking the web for how to optimise a $kind for $goal"
  if msoa_ai_search "how to optimize $kind compression $goal" "$tmp/search.html"; then
    msoa_ai_parse_results "$tmp/search.html" | head -3 | while IFS='	' read -r title url; do
      printf '  %s\n    %s\n' "$title" "$url"
    done
  else
    msoa_warn "no answer: ${MSOAg_NET_ERROR:-offline}"
  fi
}

# msoa_ai_save_plan ... — the machine-readable record of what was decided.
msoa_ai_save_plan() {
  local target="$1" kind="$2" goal="$3" before="$4" after="$5" ms="$6"
  local level="$7" method="$8" file="$9" ranked="${10}" as_json="${11}"
  local state report plan_line
  state=$(msoa_ai_state)
  report="$state/last-plan.json"
  plan_line=$(printf '%s\n' "$ranked" | head -1)
  {
    printf '{\n'
    printf '  "model": "msoa-0.5b",\n'
    printf '  "target": "%s",\n' "$(msoa_json_escape "$target")"
    printf '  "kind": "%s",\n' "$(msoa_json_escape "$kind")"
    printf '  "goal": "%s",\n' "$(msoa_json_escape "$goal")"
    printf '  "plan": {"level": %s, "method": "%s"},\n' "$level" "$method"
    printf '  "bytes_before": %s,\n' "$before"
    printf '  "bytes_after": %s,\n' "$after"
    printf '  "ms": %s,\n' "$ms"
    printf '  "output": "%s"\n' "$(msoa_json_escape "$file")"
    printf '}\n'
  } >"$report" 2>/dev/null || true

  if [ "$as_json" = "1" ]; then
    cat "$report" >&3
  else
    msoa_note "plan recorded: $report"
  fi
}
