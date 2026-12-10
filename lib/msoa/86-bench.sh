# shellcheck shell=bash
#
# MSoA-bench — the benchmark the optimiser is scored on.
#
# Twelve payloads, generated from a seed rather than shipped, six shapes as a
# file and as a tree, every plan the host can run measured for real. The score
# is not "does it pick plan X": it is the utility the model's choice actually
# earns against the best plan measured on this machine, per objective, with the
# same log-gain formula the training labels use.
#
# The payload generator, the formulas and the JSON record are shared with the
# Windows port (win/lib/86-bench.ps1) on purpose: both suites run this
# benchmark and compare the plan each build chooses. Anything that makes one
# platform disagree with the other is a bug in one of them, not a difference in
# the benchmark.
#
#   msoa bench                 the table
#   msoa bench --json          the record (payload digests, every decision)
#   msoa bench --keep <dir>    keep the generated payloads there

MSOAg_BENCH_CASES="${MSOAg_BENCH_CASES:-$MSOAg_DATA/bench/cases.tsv}"
MSOAg_BENCH_VERSION=1

# msoa_bench_cases — "id kind shape size" per line, header dropped.
msoa_bench_cases() {
  local file="$MSOAg_BENCH_CASES"
  if [ -r "$file" ]; then
    awk -F'\t' 'NR > 1 && $1 != "" { print $1, $2, $3, $4 }' "$file"
    return 0
  fi
  # The built-in list, so an old install still has a benchmark.
  cat <<'EOF'
text-file file text 262144
text-dir dir text 262144
source-file file source 524288
source-dir dir source 524288
binary-file file binary 524288
binary-dir dir binary 524288
skewed-file file skewed 524288
skewed-dir dir skewed 524288
mixed-file file mixed 524288
mixed-dir dir mixed 524288
zeros-file file zeros 131072
zeros-dir dir zeros 131072
EOF
}

# msoa_bench_payload <shape> <size> <dir> — writes the payload and prints the
# path to pack (a file, or the directory for a tree).
#
# The bytes are fixed by the shape and the size alone: text and source are the
# same paragraph and the same code lines repeated, zeros are zeros, and the
# incompressible shapes come from a 31-bit linear congruential generator seeded
# with the size. The Windows port runs the same arithmetic, which is what lets
# the two builds compare digests instead of trusting each other.
msoa_bench_payload() {
  local shape="$1" size="$2" dir="$3"
  # Only the parent: making $dir itself would turn a file payload into a
  # folder of parts. For a tree the caller creates the directory first.
  mkdir -p "$(dirname "$dir")" || return 1
  perl -e '
    my ($shape, $size, $dir) = @ARGV;
    my $text_unit = "msoa bench payload, plan selection, measured bytes per level of deflate\n";
    my $buf;
    my $x = 12345 + $size;
    my $lcg = sub {
      my $n = shift;
      my $out = "";
      while (length($out) < $n) {
        # 1103515245 * x + 12345 mod 2^31, high byte: same numbers in PowerShell.
        $x = (1103515245 * $x + 12345) % 2147483648;
        $out .= chr(int($x / 65536) % 256);
      }
      return substr($out, 0, $n);
    };
    my $text = sub {
      my $n = shift;
      my $out = $text_unit x (int($n / length($text_unit)) + 1);
      return substr($out, 0, $n);
    };
    my $source = sub {
      my $n = shift;
      my $out = "";
      my $i = 0;
      while (length($out) < $n) {
        $out .= sprintf("def step_%d(value):\n    return value * %d + %d\n", $i % 97, ($i % 13) + 1, $i);
        $i++;
      }
      return substr($out, 0, $n);
    };
    if ($shape eq "zeros") { $buf = "\0" x $size }
    elsif ($shape eq "text") { $buf = $text->($size) }
    elsif ($shape eq "source") { $buf = $source->($size) }
    elsif ($shape eq "binary") { $buf = $lcg->($size) }
    elsif ($shape eq "mixed") { $buf = $text->(int($size / 2)) . $lcg->($size - int($size / 2)) }
    elsif ($shape eq "skewed") { $buf = $text->(int($size / 10)) . ("\0" x ($size - int($size / 10))) }
    else { die "unknown shape: $shape\n" }
    if (-d $dir) {
      my $parts = 20;
      my $each = int($size / $parts);
      for my $i (0 .. $parts - 1) {
        my $off = $i * $each;
        my $len = ($i == $parts - 1) ? ($size - $off) : $each;
        open(my $fh, ">", sprintf("%s/f%02d.dat", $dir, $i)) or die $!;
        binmode $fh;
        print $fh substr($buf, $off, $len);
        close $fh;
      }
      print "$dir\n";
    } else {
      open(my $fh, ">", $dir) or die $!;
      binmode $fh;
      print $fh $buf;
      close $fh;
      print "$dir\n";
    }
  ' "$shape" "$size" "$dir"
}

# msoa_bench_digest <path> — one digest for the whole payload, so the two ports
# can prove they generated the same bytes.
msoa_bench_digest() {
  local t="$1" tmp
  if [ -d "$t" ]; then
    tmp=$(msoa_tmpdir)
    find "$t" -type f | LC_ALL=C sort | while IFS= read -r f; do
      cat "$f"
    done >"$tmp/all"
    msoa_bench_digest_file "$tmp/all"
  else
    msoa_bench_digest_file "$t"
  fi
}

msoa_bench_digest_file() {
  # md5 on macOS, openssl md5 everywhere else (it is on macOS too). Both print
  # the same MD5 hex, which is what the two ports compare.
  if command -v md5 >/dev/null 2>&1; then
    md5 -q "$1" 2>/dev/null || true
  elif command -v openssl >/dev/null 2>&1; then
    openssl md5 "$1" 2>/dev/null | awk '{ print $NF }'
  fi
}

# msoa_bench_utility <payload> <bytes> <ms> <slowest-ms> <goal>
msoa_bench_utility() {
  awk -v p="$1" -v b="$2" -v ms="$3" -v worst="$4" -v goal="$5" 'BEGIN {
    p = p + 0
    b = b + 0
    ms = ms + 0
    worst = worst + 0
    if (p < 1) p = 1
    if (b < 1) b = 1
    if (ms < 1) ms = 1
    if (worst < 1) worst = 1
    gain = log(p / b)
    speed = log(worst / ms)
    if (goal == "size") u = gain + 0.02 * speed
    else if (goal == "speed") u = speed + 0.25 * gain
    else u = 0.5 * gain + 0.5 * speed
    printf "%.6f\n", u
  }'
}

msoa_cmd_bench() {
  local as_json=0 keep=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) as_json=1; shift ;;
      --keep) [ $# -ge 2 ] || msoa_die "bench: --keep needs a directory"; case "$2" in -*) msoa_die "bench: --keep needs a value, not an option" ;; esac; keep="$2"; shift 2 ;;
      --keep=*) keep="${1#*=}"; shift ;;
      -h | --help) msoa_cmd_help bench; return 0 ;;
      --) shift ;;
      *) msoa_die "bench: unknown option: $1 (see: msoa help bench)" ;;
    esac
  done

  local model="$MSOAg_AI_MODEL"
  [ -s "$model" ] || msoa_die "bench needs the model: run msoa ai --pull"
  local params
  params=$(msoa_ai_model_params)
  [ -n "$params" ] || params="?"

  local tmp
  tmp=$(msoa_tmpdir)
  local keep_dir=""
  if [ -n "$keep" ]; then
    mkdir -p "$keep" || msoa_die "bench: cannot write to $keep"
    keep_dir=$(cd "$keep" && pwd)
  fi

  # One row per case and objective, in a fixed order, so the record can be
  # diffed against the Windows one after the measured columns are dropped.
  local rows="$tmp/rows.jsonl" summary="$tmp/summary.tsv" table="$tmp/table.txt"
  : >"$rows"
  : >"$summary"
  : >"$table"

  local id kind shape size payload target digest prof plans
  local plan_line level method bytes ms
  local -a p_level p_method p_bytes p_ms
  local i n worst goal best_u best_plan chosen chosen_bytes chosen_ms
  local goal_line exact regret ratio chosen_desc chosen_level chosen_method

  while read -r id kind shape size; do
    [ -n "$id" ] || continue
    local case_dir="$tmp/$id"
    mkdir -p "$case_dir" || msoa_die "bench: cannot create $case_dir"
    if [ "$kind" = "dir" ]; then
      mkdir -p "$case_dir/payload" || msoa_die "bench: cannot create $case_dir/payload"
      payload=$(msoa_bench_payload "$shape" "$size" "$case_dir/payload") || msoa_die "bench: generator failed for $id"
    else
      payload=$(msoa_bench_payload "$shape" "$size" "$case_dir/payload.bin") || msoa_die "bench: generator failed for $id"
    fi
    target="$payload"
    digest=$(msoa_bench_digest "$target")

    prof=$(msoa_ai_profile "$target")
    printf '%s\n' "$prof" >"$case_dir/profile"

    # Measure every plan the host supports, once, for this payload.
    p_level=(); p_method=(); p_bytes=(); p_ms=()
    plans=$(msoa_ai_plans)
    i=0
    while read -r level method; do
      [ -n "$level" ] || continue
      local archive="$case_dir/plan-$level-$method.zip"
      local got
      if ! got=$(msoa_ai_build "$target" "$(printf '%s\n' "$prof" | awk '$1=="kind"{print $2}')" \
        "$level" "$method" "$archive" 0); then
        continue
      fi
      set -- $got
      p_level[i]="$level"
      p_method[i]="$method"
      p_bytes[i]="$1"
      p_ms[i]="$2"
      i=$((i + 1))
    done <<EOF
$plans
EOF
    n=$i
    [ "$n" -gt 0 ] || msoa_die "bench: no plan could be measured for $id"

    local payload_bytes
    payload_bytes=$(printf '%s\n' "$prof" | awk '$1=="bytes"{print $2}')
    [ -n "$payload_bytes" ] || payload_bytes=1

    printf '%-12s %-6s %-44s %8s\n' "$id" "$kind" "$(printf '%s\n' "$prof" | awk '$1=="kind"{print $2}')" "$(msoa_ai_human "$payload_bytes")" >>"$table"

    for goal in size speed balanced; do
      # The model's choice for *this* objective: the scorer reads the goal from
      # the profile, and ranking without it would answer "balanced" every time.
      { cat "$case_dir/profile"; printf 'goal %s\n' "$goal"; } >"$case_dir/profile-$goal"
      plan_line=$(msoa_ai_rank "$case_dir/profile-$goal" "$model" | head -1)
      chosen_level=$(printf '%s\n' "$plan_line" | awk '{ print $2 }')
      chosen_method=$(printf '%s\n' "$plan_line" | awk '{ print $3 }')

      # Slowest plan for this payload: the speed term is a ratio against it.
      worst=0
      i=0
      while [ "$i" -lt "$n" ]; do
        if [ "${p_ms[i]}" -gt "$worst" ]; then worst="${p_ms[i]}"; fi
        i=$((i + 1))
      done
      best_u="-999999"
      best_plan=""
      best_bytes=""
      best_ms=""
      chosen_bytes=""; chosen_ms=""
      i=0
      while [ "$i" -lt "$n" ]; do
        local u
        u=$(msoa_bench_utility "$payload_bytes" "${p_bytes[i]}" "${p_ms[i]}" "$worst" "$goal")
        if [ "${p_level[$i]}" = "$chosen_level" ] && [ "${p_method[$i]}" = "$chosen_method" ]; then
          chosen_bytes="${p_bytes[i]}"
          chosen_ms="${p_ms[i]}"
        fi
        if awk -v a="$u" -v b="$best_u" 'BEGIN { exit !(a > b) }'; then
          best_u="$u"
          best_plan="${p_level[i]} ${p_method[i]}"
          best_bytes="${p_bytes[i]}"
          best_ms="${p_ms[i]}"
        fi
        i=$((i + 1))
      done
      if [ -z "$chosen_bytes" ]; then
        # The model picked a plan this host cannot run (bzip2 without support):
        # score it as the worst decision rather than hiding it.
        chosen_bytes="$payload_bytes"
        chosen_ms=0
      fi
      local chosen_u
      chosen_u=$(msoa_bench_utility "$payload_bytes" "$chosen_bytes" "$chosen_ms" "$worst" "$goal")
      regret=$(awk -v a="$best_u" -v b="$chosen_u" 'BEGIN { d = a - b; if (d < 0) d = 0; printf "%.4f\n", d }')
      exact=0
      [ "$best_plan" = "$chosen_level $chosen_method" ] && exact=1
      ratio="0.0000"
      case "$best_bytes" in ''|*[!0-9]*) best_bytes=0 ;; esac
      if [ "$best_bytes" -gt 0 ] 2>/dev/null; then
        ratio=$(awk -v a="$chosen_bytes" -v b="$best_bytes" 'BEGIN { printf "%.4f\n", (a / b) - 1 }')
      fi

      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$id" "$digest" "$goal" "$chosen_level $chosen_method" "$best_plan" "$exact" \
        "$regret" "$chosen_bytes" "$best_bytes" "$chosen_ms" "$ratio" >>"$summary"
      printf '{"case":"%s","digest":"%s","objective":"%s","chosen":"%s","best":"%s","exact":%s,"regret":%s,"bytes":%s,"bytes_best":%s,"ms":%s,"bytes_over_best":%s}\n' \
        "$id" "$digest" "$goal" "$chosen_level $chosen_method" "$best_plan" "$exact" \
        "$regret" "$chosen_bytes" "$best_bytes" "$chosen_ms" "$ratio" >>"$rows"
    done
  done <<EOF
$(msoa_bench_cases)
EOF

  local cases
  cases=$(awk -F'\t' '{ print $1 }' "$summary" | sort -u | wc -l | tr -d ' ')

  if [ "$as_json" = "1" ]; then
    printf '{"benchmark":"msoa-bench","version":%s,"platform":"%s","model":{"file":"%s","parameters":%s},"cases":%s,"objectives":["size","speed","balanced"],"rows":[' \
      "$MSOAg_BENCH_VERSION" "macos" "$(basename "$model")" "$params" "$cases"
    awk 'NR > 1 { printf "," } { printf "%s", $0 }' "$rows"
    printf ']}\n'
  else
    msoa_step "MSoA-bench"
    printf '  cases          %s (six shapes, a file and a tree each)\n' "$cases"
    printf '  model          %s, %s parameters\n' "$(basename "$model")" "$params"
    printf '  plans          %s\n' "$(msoa_ai_plans | awk '{ printf "%s%s %s", (NR > 1 ? ", " : ""), $1, $2 }')"
    printf '  score          utility gained against the best plan measured here\n'
    printf '\n'
    printf '  %-12s %-6s %-10s %-12s %-12s %s\n' case objective chosen best bytes regret
    awk -F'\t' '{ printf "  %-12s %-6s %-10s %-12s %-12s %s\n", $1, $3, $4, $5, $9, $7 }' "$summary"
    printf '\n'
    for goal in size speed balanced; do
      awk -F'\t' -v g="$goal" '
        $3 == g { total++; if ($6 == 1) exact++; regret += $7; if ($11 > 0) over += $11; if ($11 > worst && $11 > 0) worst = $11 }
        END {
          if (total > 0) printf "  %-9s exact %d/%d   mean regret %.4f   mean size %+.1f%%   worst %+.1f%%\n",
            g, exact, total, regret / total, 100 * over / total, 100 * worst
        }' "$summary"
    done
    if [ -n "$keep_dir" ]; then
      printf '\n  payloads kept in %s\n' "$keep_dir"
      cp -R "$tmp"/. "$keep_dir"/ 2>/dev/null || true
    fi
  fi
  return 0
}
