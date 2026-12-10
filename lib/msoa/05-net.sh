# shellcheck shell=bash
#
# MSoA — the one network layer.
#
# Every request MSoA makes (the GitHub release API, the compatibility table,
# Sparkle appcasts, app downloads) goes through the helpers in this file, so one
# place decides how a request is made instead of each command calling curl with
# its own flags:
#
#   * a connect timeout and a total timeout, plus retries on a transient
#     failure, instead of one silent attempt that fails on a bad Wi-Fi minute
#   * a real User-Agent (the GitHub API rejects requests without one)
#   * an optional token for api.github.com, so a shared IP does not run into the
#     anonymous 60 requests/hour limit
#   * a mirror: raw.githubusercontent.com content also exists on the jsDelivr
#     CDN, which is used when the raw host does not answer
#   * a conditional cache (ETag / If-None-Match): a repeated sysupdate or version
#     check costs a 304 instead of a download, and the last good copy is used
#     when the network is down
#   * MSOA_OFFLINE=1, which turns every request into an immediate, honest
#     failure instead of a long stall on a machine with no network
#
# Environment:
#   MSOA_OFFLINE=1            never touch the network
#   MSOA_NET_TIMEOUT=<s>      total timeout per request (default 30)
#   MSOA_NET_RETRIES=<n>      retries after a transient failure (default 2)
#   MSOA_GITHUB_TOKEN=<tok>   token for api.github.com (GITHUB_TOKEN is read too)
#   MSOA_MIRROR=auto|off      CDN fallback for raw.githubusercontent.com
#   MSOA_CACHE_TTL=<s>        how long a cached response stays fresh (default 300)
#
# The token is read from the environment, sent as a header and never printed,
# logged or written anywhere.

MSOAg_NET_STATUS=""
MSOAg_NET_TIME=""
MSOAg_NET_ERROR=""
MSOAg_NET_VIA=""
MSOAg_NET_MIRRORED=0
MSOAg_NET_CACHE="none"

# ---------------------------------------------------------------------------
# configuration
# ---------------------------------------------------------------------------

msoa_net_offline() {
  case "${MSOA_OFFLINE:-}" in
    1 | yes | true | on) return 0 ;;
  esac
  return 1
}

msoa_net_number() { # <value> <fallback> — a non-negative integer or the fallback
  case "${1:-}" in
    '' | *[!0-9]*) printf '%s\n' "$2" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

msoa_net_timeout() { msoa_net_number "${MSOA_NET_TIMEOUT:-}" 30; }
msoa_net_retries() { msoa_net_number "${MSOA_NET_RETRIES:-}" 2; }

msoa_net_token() {
  local t="${MSOA_GITHUB_TOKEN:-${GITHUB_TOKEN:-${GH_TOKEN:-}}}"
  printf '%s' "$t"
}

msoa_net_mirror_mode() {
  case "${MSOA_MIRROR:-auto}" in
    off | no | 0) printf 'off\n' ;;
    *) printf 'auto\n' ;;
  esac
}

msoa_net_state() {
  if msoa_net_offline; then
    printf 'offline (MSOA_OFFLINE=1)\n'
  else
    printf 'online\n'
  fi
}

msoa_net_user_agent() {
  local os arch
  os=$(uname -s 2>/dev/null) || os="unknown"
  arch=$(msoa_host_arch 2>/dev/null) || arch=""
  [ -n "$arch" ] || arch=$(uname -m 2>/dev/null)
  printf 'msoa/%s (%s; %s)\n' "${MSOAg_VERSION:-dev}" "$os" "${arch:-unknown}"
}

# ---------------------------------------------------------------------------
# mirrors
# ---------------------------------------------------------------------------

# msoa_net_candidates <url> — the URL itself, then any mirror of it, best first.
msoa_net_candidates() { # <url>
  local url="$1" rest owner repo ref path
  printf '%s\n' "$url"
  [ "$(msoa_net_mirror_mode)" = "auto" ] || return 0
  case "$url" in
    https://raw.githubusercontent.com/*) ;;
    *) return 0 ;;
  esac
  rest="${url#https://raw.githubusercontent.com/}"
  owner="${rest%%/*}"
  rest="${rest#*/}"
  repo="${rest%%/*}"
  rest="${rest#*/}"
  ref="${rest%%/*}"
  # owner/repo/ref without a path has nothing to mirror.
  case "$rest" in
    */*) path="${rest#*/}" ;;
    *) return 0 ;;
  esac
  [ -n "$owner" ] && [ -n "$repo" ] && [ -n "$ref" ] && [ -n "$path" ] || return 0
  printf 'https://cdn.jsdelivr.net/gh/%s/%s@%s/%s\n' "$owner" "$repo" "$ref" "$path"
}

# ---------------------------------------------------------------------------
# requests
# ---------------------------------------------------------------------------

# msoa_net_curl <args...> — curl with the shared policy applied.
msoa_net_curl() {
  local tmo ret connect
  tmo=$(msoa_net_timeout)
  ret=$(msoa_net_retries)
  connect=10
  [ "$tmo" -ge 10 ] || connect="$tmo"
  [ "$connect" -gt 0 ] || connect=1
  curl -sSL --compressed \
    --connect-timeout "$connect" --max-time "$tmo" \
    --retry "$ret" --retry-delay 1 --retry-connrefused \
    -A "$(msoa_net_user_agent)" \
    "$@"
}

# msoa_net_request <url> <out> [headers-file] [extra curl args...]
# One attempt against one URL, no mirror and no cache.
# Sets MSOAg_NET_STATUS (HTTP status when curl reports one), MSOAg_NET_TIME
# (seconds) and MSOAg_NET_ERROR. Returns 0 only for a 2xx answer.
msoa_net_request() {
  local url="$1" out="$2" hdr="${3:-}" code token
  local -a extra
  shift 2
  [ $# -gt 0 ] && shift
  extra=()
  case "$url" in
    https://api.github.com/*)
      token=$(msoa_net_token)
      if [ -n "$token" ]; then
        extra[${#extra[@]}]=-H
        extra[${#extra[@]}]="Authorization: Bearer $token"
      fi
      extra[${#extra[@]}]=-H
      extra[${#extra[@]}]="Accept: application/vnd.github+json"
      extra[${#extra[@]}]=-H
      extra[${#extra[@]}]="X-GitHub-Api-Version: 2022-11-28"
      ;;
  esac
  if [ -n "$hdr" ]; then
    extra[${#extra[@]}]=-D
    extra[${#extra[@]}]="$hdr"
  fi

  MSOAg_NET_STATUS=""
  MSOAg_NET_TIME=""
  MSOAg_NET_ERROR=""

  # Download to a temporary file first, so a failed or truncated transfer never
  # clobbers an existing file and never leaves a half-written one behind.
  local tmpout="${out}.msoa-partial"
  rm -f "$tmpout" 2>/dev/null || true
  code=$(msoa_net_curl "${extra[@]}" -o "$tmpout" \
    -w '%{http_code} %{time_total}' "$@" "$url" 2>/dev/null) || {
    rm -f "$tmpout" 2>/dev/null || true
    MSOAg_NET_ERROR="could not reach $url"
    return 1
  }
  MSOAg_NET_STATUS="${code%% *}"
  MSOAg_NET_TIME="${code#* }"
  [ "$MSOAg_NET_TIME" = "$code" ] && MSOAg_NET_TIME=""

  # A 304 has no body: that is expected, not a truncated download.
  if [ "$MSOAg_NET_STATUS" != "304" ]; then
    # A truncated or empty body is not a complete download.
    if [ ! -s "$tmpout" ]; then
      rm -f "$tmpout" 2>/dev/null || true
      MSOAg_NET_ERROR="empty response from $url"
      return 1
    fi
    # Honour Content-Length when the server provides one.
    if [ -n "$hdr" ]; then
      cl=$(msoa_net_header "$hdr" content-length)
      if [ -n "$cl" ]; then
        sz=$(wc -c < "$tmpout" 2>/dev/null | tr -d ' ')
        case "$cl" in *[!0-9]*) cl="" ;; esac
        if [ -n "$cl" ] && [ "$sz" != "$cl" ]; then
          rm -f "$tmpout" 2>/dev/null || true
          MSOAg_NET_ERROR="truncated response from $url ($sz of $cl bytes)"
          return 1
        fi
      fi
    fi
  fi
  if [ "$MSOAg_NET_STATUS" = "304" ]; then
    rm -f "$tmpout" 2>/dev/null || true
  else
    mv "$tmpout" "$out" 2>/dev/null || { rm -f "$tmpout"; return 1; }
  fi

  case "$MSOAg_NET_STATUS" in
    '' | 2*) return 0 ;;
    # A conditional request that matched is a success, not an error.
    304) return 0 ;;
  esac
  MSOAg_NET_ERROR="HTTP $MSOAg_NET_STATUS from $url"
  case "$url" in
    https://api.github.com/*)
      case "$MSOAg_NET_STATUS" in
        403 | 429)
          MSOAg_NET_ERROR="$MSOAg_NET_ERROR (rate limited: set MSOA_GITHUB_TOKEN)"
          ;;
      esac
      ;;
  esac
  return 1
}

# msoa_net_get <url> <out> [headers-file] — the URL, then its mirrors.
msoa_net_get() {
  local url="$1" out="$2" hdr="${3:-}" cand
  local tries=0 max_tries
  max_tries=$(( $(msoa_net_retries) + 1 ))
  [ "$max_tries" -ge 1 ] || max_tries=1
  MSOAg_NET_VIA=""
  MSOAg_NET_MIRRORED=0
  if msoa_net_offline; then
    MSOAg_NET_ERROR="offline mode (MSOA_OFFLINE=1)"
    return 1
  fi
  msoa_have curl || {
    MSOAg_NET_ERROR="curl is missing"
    return 1
  }
  while [ "$tries" -lt "$max_tries" ]; do
    tries=$((tries + 1))
    MSOAg_NET_VIA=""
    MSOAg_NET_MIRRORED=0
    while IFS= read -r cand; do
      [ -n "$cand" ] || continue
      if msoa_net_request "$cand" "$out" "$hdr"; then
        MSOAg_NET_VIA="$cand"
        [ "$cand" = "$url" ] || MSOAg_NET_MIRRORED=1
        return 0
      fi
    done <<EOF
$(msoa_net_candidates "$url")
EOF
    # Retry only on transient failures: connection errors or 5xx.
    case "${MSOAg_NET_STATUS:-}" in
      '' | 5*) ;;
      *) return 1 ;;
    esac
  done
  return 1
}

# msoa_net_get_match <url> <out> <etag> [headers-file]
# The same request with If-None-Match, so the server can answer 304 instead of
# sending the body again.
msoa_net_get_match() {
  local url="$1" out="$2" etag="$3" hdr="${4:-}" cand
  local tries=0 max_tries
  max_tries=$(( $(msoa_net_retries) + 1 ))
  [ "$max_tries" -ge 1 ] || max_tries=1
  if msoa_net_offline; then
    MSOAg_NET_ERROR="offline mode (MSOA_OFFLINE=1)"
    return 1
  fi
  msoa_have curl || {
    MSOAg_NET_ERROR="curl is missing"
    return 1
  }
  while [ "$tries" -lt "$max_tries" ]; do
    tries=$((tries + 1))
    MSOAg_NET_VIA=""
    MSOAg_NET_MIRRORED=0
    while IFS= read -r cand; do
      [ -n "$cand" ] || continue
      if msoa_net_request "$cand" "$out" "$hdr" -H "If-None-Match: $etag"; then
        MSOAg_NET_VIA="$cand"
        [ "$cand" = "$url" ] || MSOAg_NET_MIRRORED=1
        return 0
      fi
    done <<EOF
$(msoa_net_candidates "$url")
EOF
    case "${MSOAg_NET_STATUS:-}" in
      '' | 5*) ;;
      *) return 1 ;;
    esac
  done
  return 1
}

# msoa_net_header <headers-file> <name> — one response header value.
msoa_net_header() {
  [ -r "$1" ] || return 1
  grep -i "^$2:" "$1" 2>/dev/null | head -n 1 |
    sed 's/^[^:]*:[[:space:]]*//' | tr -d '\r'
}

# msoa_net_json_field <json-file> <key> — the first string value for a key.
# GitHub's release API is a shallow document; this avoids needing a JSON parser
# on a stock macOS install.
msoa_net_json_field() {
  local file="$1" key="$2"
  [ -r "$file" ] || return 1
  sed -n 's/.*"'"$key"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$file" 2>/dev/null |
    head -n 1
}

# ---------------------------------------------------------------------------
# cache
# ---------------------------------------------------------------------------

msoa_net_cache_dir() { printf '%s\n' "$MSOAg_STATE_DIR/cache"; }

msoa_file_mtime() { # <file> — epoch seconds, 0 when unknown
  # perl is a dependency anyway and its stat is identical on every macOS,
  # including 10.13 where `stat -c` does not exist and `stat -f` differs by
  # build; this keeps the function free of host-specific flags.
  local t
  t=$(perl -e 'my $t = (stat($ARGV[0]))[9]; print defined $t ? $t : 0' "$1" 2>/dev/null) || t=0
  case "$t" in
    '' | *[!0-9]*) t=0 ;;
  esac
  printf '%s\n' "$t"
}

msoa_net_cache_key() { # <url> — a short stable name, safe as a filename
  printf '%s' "$1" | cksum 2>/dev/null | awk '{ print $1 }'
}

# msoa_net_store <data> <meta> <headers> <url> <payload>
# Keeps the payload as the new cached copy and records when it was fetched and
# the ETag the server gave.
msoa_net_store() {
  local data="$1" meta="$2" hdr="$3" url="$4" payload="$5" etag
  if [ "$payload" != "$data" ]; then
    cp "$payload" "$data" 2>/dev/null || return 0
  fi
  etag=""
  [ -n "$hdr" ] && etag=$(msoa_net_header "$hdr" etag)
  {
    printf 'url\t%s\n' "$url"
    printf 'fetched\t%s\n' "$(date +%Y-%m-%dT%H:%M:%S 2>/dev/null)"
    [ -n "$etag" ] && printf 'etag\t%s\n' "$etag"
  } >"$meta" 2>/dev/null || true
  return 0
}

# msoa_net_cached <url> <out> [max-age-seconds]
# Fetch through the cache:
#   fresh        the cached copy is younger than max-age, no request was made
#   downloaded   a new copy was fetched and stored
#   revalidated  the server answered 304, the cached copy was reused
#   stale        the network failed and the last good copy was used
#   none         nothing could be used
msoa_net_cached() {
  local url="$1" out="$2" max_age key dir data meta hdr etag tmp now age
  max_age=$(msoa_net_number "${3:-${MSOA_CACHE_TTL:-300}}" 300)
  MSOAg_NET_CACHE="none"
  dir=$(msoa_net_cache_dir)
  key=$(msoa_net_cache_key "$url")
  data="$dir/get-$key.data"
  meta="$dir/get-$key.meta"
  hdr="$dir/get-$key.headers"
  tmp="$out.msoa-fetch"
  mkdir -p "$dir" 2>/dev/null || true

  now=$(date +%s 2>/dev/null) || now=0
  if [ -r "$data" ] && [ "$max_age" -gt 0 ] && [ "$now" -gt 0 ]; then
    age=$((now - $(msoa_file_mtime "$data")))
    if [ "$age" -ge 0 ] && [ "$age" -lt "$max_age" ]; then
      if cp "$data" "$out" 2>/dev/null; then
        MSOAg_NET_CACHE="fresh"
        return 0
      fi
    fi
  fi

  etag=""
  if [ -r "$meta" ]; then
    etag=$(sed -n 's/^etag[[:space:]]*//p' "$meta" 2>/dev/null | head -n 1 | tr -d '\r')
  fi

  rm -f "$hdr" 2>/dev/null || true
  if [ -n "$etag" ] && msoa_net_get_match "$url" "$tmp" "$etag" "$hdr"; then
    if [ "$MSOAg_NET_STATUS" = "304" ] && [ -r "$data" ]; then
      rm -f "$tmp" 2>/dev/null || true
      if cp "$data" "$out" 2>/dev/null; then
        msoa_net_store "$data" "$meta" "$hdr" "$url" "$data"
        MSOAg_NET_CACHE="revalidated"
        return 0
      fi
    else
      mv "$tmp" "$out" 2>/dev/null || cp "$tmp" "$out" 2>/dev/null || return 1
      rm -f "$tmp" 2>/dev/null || true
      msoa_net_store "$data" "$meta" "$hdr" "$url" "$out"
      MSOAg_NET_CACHE="downloaded"
      return 0
    fi
  elif [ -z "$etag" ] && msoa_net_get "$url" "$out" "$hdr"; then
    msoa_net_store "$data" "$meta" "$hdr" "$url" "$out"
    MSOAg_NET_CACHE="downloaded"
    return 0
  fi

  # The network failed: a copy from last time is better than no table at all.
  if [ -r "$data" ] && cp "$data" "$out" 2>/dev/null; then
    MSOAg_NET_CACHE="stale"
    return 0
  fi
  return 1
}
