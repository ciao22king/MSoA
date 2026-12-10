# shellcheck shell=bash
#
# MSoA — translation report files (~/Library/Application Support/MSoA/reports).

MSOAg_MAX_REPORTS=30

msoa_report_begin() {
  local label="$1" dir
  dir="$MSOAg_STATE_DIR/reports"
  MSOAg_REPORT=""
  MSOAg_LAST_REPORT=""
  if ! mkdir -p "$dir" 2>/dev/null; then
    return 0
  fi
  MSOAg_REPORT="$dir/$(date +%Y%m%d-%H%M%S).log"
  {
    printf 'MSoA %s\n' "$MSOAg_VERSION"
    printf 'date   : %s\n' "$(date '+%Y-%m-%d %H:%M:%S')"
    printf 'host   : %s\n' "$(msoa_describe_host)"
    printf 'input  : %s\n' "$label"
    printf '%s\n' '--------------------------------'
  } >"$MSOAg_REPORT" 2>/dev/null || MSOAg_REPORT=""
  return 0
}

msoa_report_end() {
  local result="${1:-unknown}"
  [ -n "$MSOAg_REPORT" ] || return 0
  {
    printf '%s\n' '--------------------------------'
    printf 'result : %s\n' "$result"
  } >>"$MSOAg_REPORT" 2>/dev/null
  MSOAg_LAST_REPORT="$MSOAg_REPORT"
  msoa_trim_reports
  return 0
}

msoa_trim_reports() {
  local dir="$MSOAg_STATE_DIR/reports" n f
  [ -d "$dir" ] || return 0
  n=0
  for f in "$dir"/*.log; do
    [ -e "$f" ] || continue
    n=$((n + 1))
  done
  [ "$n" -gt "$MSOAg_MAX_REPORTS" ] || return 0
  ls -1t -- "$dir"/*.log 2>/dev/null | tail -n +"$((MSOAg_MAX_REPORTS + 1))" | while IFS= read -r f; do
    rm -f "$f" 2>/dev/null || true
  done
}

msoa_cmd_history() {
  local dir="$MSOAg_STATE_DIR/reports" f result
  msoa_heading "MSoA history"
  if [ ! -d "$dir" ]; then
    msoa_say "  no translations recorded yet"
    return 0
  fi
  ls -1t -- "$dir"/*.log 2>/dev/null | head -n 20 | while IFS= read -r f; do
    result=$(sed -n 's/^result *: //p' "$f" 2>/dev/null | tail -n 1)
    printf '%s\n' "  $(basename "$f" .log)  ${result:-incomplete}"
  done
  msoa_say ""
  msoa_say "  reports live in: $dir"
}
