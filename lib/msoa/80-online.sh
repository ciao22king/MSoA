# shellcheck shell=bash
#
# msoa online — what MSoA talks to, whether it answers, and what it costs.
#
# A failed update is a bad place to discover that GitHub is rate limiting this
# IP, that a corporate proxy drops raw.githubusercontent.com, or that the app's
# Sparkle feed has moved. `msoa online` asks every endpoint the tool uses, prints
# what came back, and changes nothing.

# One probe. Appends a tab-separated row to <results>:
#   label  ok  status  seconds  url  via  error
msoa_online_probe() { # <label> <url> <body-file> <headers-file> <results>
  local label="$1" url="$2" body="$3" hdr="$4" file="$5" ok=0 err
  : >"$body" 2>/dev/null || true
  rm -f "$hdr" 2>/dev/null || true
  MSOAg_NET_VIA=""
  if msoa_net_get "$url" "$body" "$hdr"; then
    if [ -s "$body" ] || [ "${MSOAg_NET_STATUS:-}" = "304" ]; then
      ok=1
    else
      MSOAg_NET_ERROR="empty response from $url"
    fi
  fi
  err=$(printf '%s' "${MSOAg_NET_ERROR:-}" | tr '\t' ' ')
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$label" "$ok" "${MSOAg_NET_STATUS:--}" "${MSOAg_NET_TIME:--}" \
    "$url" "${MSOAg_NET_VIA:-$url}" "$err" >>"$file"
  [ "$ok" = "1" ]
}

# msoa_online_rows <results-file> — the human-readable table.
msoa_online_rows() {
  local label ok status secs url via err
  [ -r "$1" ] || return 0
  while IFS=$'\t' read -r label ok status secs url via err || [ -n "$label" ]; do
    [ -n "$label" ] || continue
    if [ "$ok" = "1" ]; then
      msoa_field "$label" "$status in ${secs}s"
      msoa_note "$url"
      [ "$via" = "$url" ] || msoa_note "via $via"
    else
      msoa_warn "$label: ${err:-no response}"
      msoa_note "$url"
    fi
  done <"$1"
}

# msoa_online_json <results-file> — a JSON array of probes.
msoa_online_json() {
  local label ok status secs url via err item sep out
  [ -r "$1" ] || {
    printf '[]'
    return 0
  }
  out=""
  sep=""
  while IFS=$'\t' read -r label ok status secs url via err || [ -n "$label" ]; do
    [ -n "$label" ] || continue
    item="{\"name\": \"$(msoa_json_escape "$label")\", \"url\": \"$(msoa_json_escape "$url")\", \"ok\": $([ "$ok" = "1" ] && printf 'true' || printf 'false'), \"status\": \"$(msoa_json_escape "$status")\", \"seconds\": \"$(msoa_json_escape "$secs")\""
    if [ "$via" != "$url" ]; then
      item="$item, \"via\": \"$(msoa_json_escape "$via")\""
    fi
    if [ "$ok" != "1" ] && [ -n "$err" ]; then
      item="$item, \"error\": \"$(msoa_json_escape "$err")\""
    fi
    out="$out$sep$item}"
    sep=", "
  done <"$1"
  printf '%s' "$out"
}

msoa_cmd_online() {
  local json=0 feeds=1 strict=0 repo ref tmp results feedresults
  local api_url table_url mirror_url
  local label ok status secs url via err
  local app plist feed n limit host okcount failedcount
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --no-feeds) feeds=0 ;;
      --strict) strict=1 ;;
      --timeout)
        [ $# -ge 2 ] || msoa_die "online: --timeout needs a value (seconds)"
        case "$2" in -*) msoa_die "online: --timeout needs a value, not an option" ;; esac
        MSOA_NET_TIMEOUT="$2"
        export MSOA_NET_TIMEOUT
        shift
        ;;
      --timeout=*)
        [ -n "${1#*=}" ] || msoa_die "online: --timeout needs a value (seconds)"
        MSOA_NET_TIMEOUT="${1#*=}"
        export MSOA_NET_TIMEOUT
        ;;
      -*) msoa_die "unknown option: $1 (see: msoa help online)" ;;
      *) msoa_die "online takes no arguments" ;;
    esac
    shift
  done

  repo=$(msoa_repo_slug)
  ref="${MSOA_REF:-main}"
  tmp=$(msoa_tmpdir)
  results="$tmp/endpoints.tsv"
  feedresults="$tmp/feeds.tsv"
  : >"$results"
  : >"$feedresults"

  api_url="https://api.github.com/repos/$repo/releases/latest"
  table_url="https://raw.githubusercontent.com/$repo/$ref/data/frameworks.tsv"
  mirror_url="https://cdn.jsdelivr.net/gh/$repo@$ref/data/frameworks.tsv"

  if ! msoa_net_offline; then
    msoa_online_probe "github api" "$api_url" "$tmp/api.json" "$tmp/api.headers" "$results" || true
    msoa_online_probe "compatibility table" "$table_url" "$tmp/table.tsv" "$tmp/table.headers" "$results" || true
    msoa_online_probe "mirror (jsdelivr)" "$mirror_url" "$tmp/mirror.tsv" "$tmp/mirror.headers" "$results" || true
  fi

  if [ "$feeds" = "1" ] && ! msoa_net_offline; then
    limit=$(msoa_net_number "${MSOA_ONLINE_FEEDS:-}" 25)
    n=0
    while IFS= read -r app; do
      [ -n "$app" ] || continue
      [ "$n" -lt "$limit" ] || break
      plist=$(msoa_app_plist "$app" 2>/dev/null) || continue
      feed=$(msoa_plist_get "$plist" SUFeedURL 2>/dev/null)
      [ -n "$feed" ] || continue
      n=$((n + 1))
      msoa_online_probe "$(basename "$app" .app)" "$feed" \
        "$tmp/feed-$n.xml" "$tmp/feed-$n.headers" "$feedresults" || true
    done <<EOF
$(msoa_installed_apps)
EOF
  fi

  okcount=$(awk -F'\t' '$2 == 1' "$results" "$feedresults" 2>/dev/null | wc -l | tr -d ' ')
  failedcount=$(awk -F'\t' '$2 == 0' "$results" "$feedresults" 2>/dev/null | wc -l | tr -d ' ')
  case "$okcount" in '' | *[!0-9]*) okcount=0 ;; esac
  case "$failedcount" in '' | *[!0-9]*) failedcount=0 ;; esac
  host=$(msoa_describe_host 2>/dev/null) || host=$(uname -s 2>/dev/null)

  if [ "$json" = "1" ]; then
    printf '{"schema": 1, "offline": %s, "host": "%s", "userAgent": "%s", "timeout": %s, "retries": %s, "mirror": "%s", "token": %s, "cache": "%s", "endpoints": [%s], "feeds": [%s], "summary": {"reachable": %s, "failed": %s}}\n' \
      "$(msoa_net_offline && printf 'true' || printf 'false')" \
      "$(msoa_json_escape "$host")" \
      "$(msoa_json_escape "$(msoa_net_user_agent)")" \
      "$(msoa_net_timeout)" \
      "$(msoa_net_retries)" \
      "$(msoa_net_mirror_mode)" \
      "$([ -n "$(msoa_net_token)" ] && printf 'true' || printf 'false')" \
      "$(msoa_json_escape "$(msoa_net_cache_dir)")" \
      "$(msoa_online_json "$results")" \
      "$(msoa_online_json "$feedresults")" \
      "$okcount" "$failedcount"
  else
    msoa_heading "MSoA online"
    msoa_field "host" "$host"
    msoa_field "network" "$(msoa_net_state)"
    msoa_field "user agent" "$(msoa_net_user_agent)"
    msoa_field "timeout" "$(msoa_net_timeout)s ($(msoa_net_retries) retries)"
    if [ -n "$(msoa_net_token)" ]; then
      msoa_field "github token" "set (authenticated requests)"
    else
      msoa_field "github token" "not set (anonymous: 60 requests/hour)"
    fi
    msoa_field "mirror" "$(msoa_net_mirror_mode)"
    msoa_field "cache" "$(msoa_net_cache_dir) ($(msoa_net_number "${MSOA_CACHE_TTL:-}" 300)s)"

    msoa_step "endpoints"
    if msoa_net_offline; then
      msoa_note "offline mode: no request was made (MSOA_OFFLINE=1)"
    else
      msoa_online_rows "$results"
    fi

    msoa_step "update feeds"
    if msoa_net_offline; then
      msoa_note "offline mode: no request was made (MSOA_OFFLINE=1)"
    elif [ "$feeds" = "0" ]; then
      msoa_note "skipped (--no-feeds)"
    elif [ -s "$feedresults" ]; then
      msoa_online_rows "$feedresults"
    else
      msoa_note "no translated app publishes an update feed"
    fi

    msoa_step "summary"
    msoa_field "reachable" "$okcount"
    msoa_field "failed" "$failedcount"
    if [ "$failedcount" -gt 0 ]; then
      if [ -z "$(msoa_net_token)" ]; then
        msoa_note "a GitHub token (MSOA_GITHUB_TOKEN) lifts the anonymous rate limit"
      fi
      msoa_note "the CDN mirror is used automatically for raw.githubusercontent.com"
      msoa_note "offline mode is MSOA_OFFLINE=1; more in: msoa help online"
    fi
  fi

  if [ "$strict" = "1" ] && [ "$failedcount" -gt 0 ]; then
    return 1
  fi
  return 0
}
