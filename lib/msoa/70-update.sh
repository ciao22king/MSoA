# shellcheck shell=bash
#
# MSoA — keeping translated apps and framework packs current.
#
#   msoa --update <app|name>   follow the app's own update feed, take the newest
#                              build this macOS can run, translate it and put it
#                              in place of the installed copy
#   msoa --update-all          the same for every app MSoA has translated
#   msoa --sysupdate           refresh the compatibility table and lower the
#                              deployment target of the framework packs, so the
#                              libraries you supply match this macOS
#
# Updates use the app's SUFeedURL (Sparkle), which most Mac apps publish. An app
# without a feed cannot be updated automatically: MSoA says so instead of
# guessing where a download lives. `--check` answers "is there anything newer?"
# from the feed alone, without downloading an installer.
#
# Every request goes through the network layer in 05-net.sh: retries, a timeout,
# a User-Agent, the CDN mirror and (for the table) a conditional cache.

# ---------------------------------------------------------------------------
# registry: apps MSoA has translated or installed
# ---------------------------------------------------------------------------

msoa_registry_file() { printf '%s\n' "$MSOAg_STATE_DIR/apps.tsv"; }

# msoa_registry_record <app> — remember this app, one line per app.
msoa_registry_record() { # <app>
  local app plist id ver file tmp p v i w
  app=$(msoa_abspath "${1%/}")
  msoa_is_app_bundle "$app" || return 0
  plist=$(msoa_app_plist "$app")
  id=$(msoa_plist_get "$plist" CFBundleIdentifier)
  ver=$(msoa_plist_get "$plist" CFBundleShortVersionString)

  mkdir -p "$MSOAg_STATE_DIR" 2>/dev/null || return 0
  file=$(msoa_registry_file)
  tmp="$file.msoa-new"
  : >"$tmp" 2>/dev/null || return 0
  if [ -r "$file" ]; then
    while IFS=$'\t' read -r p v i w || [ -n "$p" ]; do
      [ -n "$p" ] || continue
      [ "$p" = "$app" ] && continue
      if [ -n "$id" ] && [ "$i" = "$id" ]; then
        continue
      fi
      printf '%s\t%s\t%s\t%s\n' "$p" "$v" "$i" "$w" >>"$tmp"
    done <"$file"
  fi
  printf '%s\t%s\t%s\t%s\n' "$app" "$ver" "$id" "$(date +%Y-%m-%d)" >>"$tmp"
  mv "$tmp" "$file" 2>/dev/null || rm -f "$tmp" 2>/dev/null || true
  return 0
}

# Apps recorded by MSoA that are still on disk.
msoa_registry_paths() {
  local file p v i w
  file=$(msoa_registry_file)
  [ -r "$file" ] || return 0
  while IFS=$'\t' read -r p v i w || [ -n "$p" ]; do
    [ -n "$p" ] || continue
    [ -d "$p" ] && printf '%s\n' "$p"
  done <"$file"
}

# Everything MSoA has touched: the registry, plus any bundle still carrying a
# translation manifest (covers versions installed before the registry existed).
msoa_installed_apps() {
  local dir
  {
    msoa_registry_paths
    for dir in /Applications "$HOME/Applications" "$MSOAg_DEFAULT_OUTPUT"; do
      [ -d "$dir" ] || continue
      find "$dir" -maxdepth 4 -type f -name '.msoa-manifest' 2>/dev/null |
        sed -e 's#/Contents/Resources/\.msoa-manifest$##' \
            -e 's#/Contents/\.msoa-manifest$##'
    done
  } | sort -u
}

# msoa_find_app <path|bundle id|name> — prints the .app path.
msoa_find_app() {
  local want="$1" file p v i w name dir cand
  [ -n "$want" ] || return 1
  if msoa_is_app_bundle "$want"; then
    msoa_abspath "$want"
    return 0
  fi

  file=$(msoa_registry_file)
  if [ -r "$file" ]; then
    while IFS=$'\t' read -r p v i w || [ -n "$p" ]; do
      [ -n "$p" ] || continue
      [ -d "$p" ] || continue
      name=$(basename "$p" .app)
      if [ "$i" = "$want" ] || [ "$(basename "$p")" = "$want" ] ||
        [ "$name" = "$want" ] || [ "$name" = "${want%.app}" ]; then
        printf '%s\n' "$p"
        return 0
      fi
    done <"$file"
  fi

  name="${want%.app}"
  for dir in /Applications "$HOME/Applications" "$MSOAg_DEFAULT_OUTPUT"; do
    for cand in "$dir/$name.app" "$dir/$want"; do
      if msoa_is_app_bundle "$cand"; then
        msoa_abspath "$cand"
        return 0
      fi
    done
  done
  return 1
}

# ---------------------------------------------------------------------------
# Sparkle appcast: find the newest build this macOS can run
# ---------------------------------------------------------------------------

# One line per release: version<TAB>build<TAB>minimum macOS<TAB>url
msoa_appcast_items() { # <feed file>
  awk '
    function tagval(s, name,   v, pat) {
      pat = "<" name ">[^<]*"
      if (match(s, pat)) {
        v = substr(s, RSTART + length(name) + 2, RLENGTH - length(name) - 2)
        return v
      }
      return ""
    }
    function attrval(s, name,   pat) {
      pat = name "=\"[^\"]*\""
      if (match(s, pat)) {
        v = substr(s, RSTART + length(name) + 2, RLENGTH - length(name) - 3)
        return v
      }
      return ""
    }
    /<item[ >]/ { in_item = 1; ver = ""; build = ""; minos = ""; url = "" }
    in_item {
      v = tagval($0, "sparkle:shortVersionString"); if (v != "") ver = v
      v = tagval($0, "sparkle:version"); if (v != "") build = v
      v = attrval($0, "sparkle:shortVersionString"); if (v != "") ver = v
      v = attrval($0, "sparkle:version"); if (v != "") build = v
      v = tagval($0, "sparkle:minimumSystemVersion"); if (v != "") minos = v
      v = attrval($0, "sparkle:minimumSystemVersion"); if (v != "") minos = v
      v = attrval($0, "url"); if (v != "") url = v
    }
    /<\/item>/ {
      if (url != "") printf "%s\t%s\t%s\t%s\n", ver, build, minos, url
      in_item = 0
    }
  ' "$1"
}

# msoa_appcast_best <feed file> <installed version> <installed build>
# Prints version<TAB>build<TAB>minimum macOS<TAB>url, or nothing when the
# installed copy is already the newest one this macOS can run.
msoa_appcast_best() {
  local feed="$1" installed="${2:-}" installed_build="${3:-}" host
  local ver build minos url best="" bestver="" bestbuild="" bestminos=""
  local cmp cb
  host=$(msoa_os_version)
  [ -r "$feed" ] || return 0

  while IFS=$'\t' read -r ver build minos url || [ -n "$url" ]; do
    [ -n "$url" ] || continue
    url=$(printf '%s' "$url" | sed 's/&amp;/\&/g')
    # A release that asks for a newer macOS cannot be translated in place.
    if [ -n "$minos" ] && ! msoa_version_ge "$host" "$minos"; then
      continue
    fi
    if [ -n "$installed" ]; then
      cmp=$(msoa_vercmp "${ver:-0}" "$installed")
      if [ "$cmp" = "0" ] && [ -n "$build" ] && [ -n "$installed_build" ]; then
        cb=$(msoa_vercmp "$build" "$installed_build")
        [ "$cb" = "1" ] || continue
      elif [ "$cmp" != "1" ]; then
        continue
      fi
    fi
    if [ -z "$bestver" ] || [ "$(msoa_vercmp "${ver:-0}" "$bestver")" = "1" ] || \
      { [ "$(msoa_vercmp "${ver:-0}" "$bestver")" = "0" ] && [ -n "$build" ] && [ -n "$bestbuild" ] && [ "$(msoa_vercmp "$build" "$bestbuild")" = "1" ]; }; then
      bestver="${ver:-0}"
      bestbuild="$build"
      bestminos="$minos"
      best="$url"
    fi
  done < <(msoa_appcast_items "$feed")

  [ -n "$best" ] || return 0
  printf '%s\t%s\t%s\t%s\n' "$bestver" "$bestbuild" "$bestminos" "$best"
}

# ---------------------------------------------------------------------------
# update
# ---------------------------------------------------------------------------

# msoa_update_app <app|name> [mode]
# mode: update (default) | dry | check
# 0 = updated, or an update is available when checking; 2 = no update feed;
# 3 = already current; 1 = failed (offline, no response, download or translate).
msoa_update_app() {
  local what="$1" mode="${2:-update}" app plist feed tmp feedfile best
  local ver build minos url oldver oldbuild newver newbuild newer
  local dl out backup

  if ! app=$(msoa_find_app "$what"); then
    msoa_warn "no app found for: $what (give a path, a name or a bundle id)"
    return 1
  fi

  msoa_heading "MSoA update: $(basename "$app" .app)"
  msoa_field "installed" "$app"
  msoa_analyze "$app"
  oldver="$AN_VERSION"
  oldbuild="$AN_BUILD"
  msoa_field "version" "${oldver:-unknown}${oldbuild:+ (build $oldbuild)}"

  plist=$(msoa_app_plist "$app")
  feed=$(msoa_plist_get "$plist" SUFeedURL)
  if [ -z "$feed" ]; then
    msoa_warn "this app publishes no update feed (no SUFeedURL in its Info.plist)"
    msoa_note "download the new version yourself, then:  msoa install <installer>"
    return 2
  fi
  msoa_field "feed" "$feed"

  if msoa_net_offline; then
    msoa_warn "offline mode (MSOA_OFFLINE=1): not checking for updates"
    return 1
  fi
  tmp=$(msoa_tmpdir)
  feedfile="$tmp/appcast.xml"
  if ! msoa_net_get "$feed" "$feedfile"; then
    msoa_warn "could not read the update feed: $feed (${MSOAg_NET_ERROR:-no response})"
    return 1
  fi

  best=$(msoa_appcast_best "$feedfile" "$oldver" "$oldbuild")
  if [ -z "$best" ]; then
    msoa_ok "already up to date (${oldver:-unknown})"
    return 3
  fi
  ver=$(printf '%s' "$best" | cut -f1)
  build=$(printf '%s' "$best" | cut -f2)
  minos=$(printf '%s' "$best" | cut -f3)
  url=$(printf '%s' "$best" | cut -f4)
  msoa_field "available" "${ver}${build:+ (build $build)}${minos:+ on macOS >= $minos}"

  if [ "$mode" = "check" ]; then
    msoa_ok "update available: ${ver}${build:+ (build $build)}"
    msoa_note "run the same command without --check to install it"
    return 0
  fi
  if [ "$mode" = "dry" ]; then
    msoa_note "dry run: would download $url, translate it and replace the installed app"
    return 0
  fi
  if [ ! -w "$(dirname "$app")" ]; then
    msoa_warn "cannot write to $(dirname "$app"); move the app or run with sudo"
    return 1
  fi

  dl="$tmp/$(basename "${url%%\?*}")"
  msoa_note "downloading $(basename "$dl")"
  if ! msoa_net_get "$url" "$dl"; then
    msoa_warn "download failed: $url (${MSOAg_NET_ERROR:-no response})"
    return 1
  fi

  # Build the new version beside the installed one, then swap: the old app is
  # never deleted before the replacement exists and verifies.
  MSOAg_OPT_FORMAT="app"
  MSOAg_OPT_OUTPUT="$tmp/out"
  MSOAg_OPT_FORCE=1
  MSOAg_OPT_REPLACE=1
  MSOAg_OPT_TARGET=""
  MSOAg_OPT_DRY=0
  MSOAg_OPT_STRICT=0
  MSOAg_COMMAND="update"
  if [ "$MSOAg_OPT_NO_OPTIMIZE" = "1" ]; then
    MSOAg_OPT_OPTIMIZE=0
  else
    MSOAg_OPT_OPTIMIZE=1
  fi

  if ! msoa_translate "$dl"; then
    msoa_dmg_detach
    msoa_warn "the new build could not be translated; the installed app is untouched"
    return 1
  fi
  msoa_dmg_detach

  # The feed can advertise a build number that the payload does not carry.
  # Never swap in a copy that is not actually newer: that would loop forever.
  newver=$(msoa_plist_get "$(msoa_app_plist "$MSOAg_LAST_OUTPUT")" CFBundleShortVersionString)
  newbuild=$(msoa_plist_get "$(msoa_app_plist "$MSOAg_LAST_OUTPUT")" CFBundleVersion)
  newer=0
  if [ -z "$oldver" ] || [ -z "$newver" ]; then
    newer=1
  else
    case "$(msoa_vercmp "$newver" "$oldver")" in
      1) newer=1 ;;
      0)
        if [ -n "$newbuild" ] && [ -n "$oldbuild" ] &&
          [ "$(msoa_vercmp "$newbuild" "$oldbuild")" = "1" ]; then
          newer=1
        fi
        ;;
    esac
  fi
  if [ "$newer" != "1" ]; then
    msoa_ok "already up to date (${oldver:-unknown}): the download carries no newer build"
    return 3
  fi

  backup="$app.msoa-previous"
  if [ -e "$backup" ]; then
    mv "$backup" "$backup.$(date +%s)" 2>/dev/null || rm -rf "$backup" 2>/dev/null || true
  fi
  if ! mv "$app" "$backup" 2>/dev/null; then
    msoa_warn "could not move the installed app aside; nothing was changed"
    return 1
  fi
  if mv "$MSOAg_LAST_OUTPUT" "$app" 2>/dev/null; then
    rm -rf "$backup" 2>/dev/null || true
    msoa_register_app "$app"
  else
    mv "$backup" "$app" 2>/dev/null || msoa_warn "restore failed: $backup"
    msoa_warn "the new build could not be installed; the old one is back in place"
    return 1
  fi

  msoa_registry_record "$app"
  msoa_heading "Updated"
  msoa_field "app" "$app"
  msoa_field "from" "${oldver:-unknown}"
  msoa_field "to" "$(msoa_plist_get "$(msoa_app_plist "$app")" CFBundleShortVersionString)"
  msoa_note "launch it with:  open \"$app\""
  return 0
}

msoa_cmd_update() {
  local mode="update" what="" rc=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --update) ;; # accepted: "msoa App.app --update"
      --check | -c) mode="check" ;;
      --dry-run | -n) mode="dry" ;;
      -*) msoa_die "unknown option: $1 (see: msoa help update)" ;;
      *)
        [ -z "$what" ] || msoa_die "update takes one app (use --update-all for all of them)"
        what="$1"
        ;;
    esac
    shift
  done
  [ -n "$what" ] || msoa_die "usage: msoa --update <app|name>"
  msoa_require_macos

  if msoa_update_app "$what" "$mode"; then
    rc=0
  else
    rc=$?
    case "$rc" in
      3) rc=0 ;;
      *) rc=1 ;;
    esac
  fi
  return "$rc"
}

msoa_cmd_update_all() {
  local mode="update" tmp apps app rc count=0 updated=0 available=0
  local current=0 skipped=0 failed=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --check | -c) mode="check" ;;
      --dry-run | -n) mode="dry" ;;
      -*) msoa_die "unknown option: $1" ;;
      *) msoa_die "update-all takes no arguments" ;;
    esac
    shift
  done
  msoa_require_macos

  tmp=$(msoa_tmpdir)
  apps="$tmp/apps"
  msoa_installed_apps >"$apps"
  count=$(grep -c . "$apps" 2>/dev/null)
  case "$count" in '' | *[!0-9]*) count=0 ;; esac

  msoa_heading "MSoA update-all"
  if [ "$count" -eq 0 ]; then
    msoa_say "  no translated apps recorded yet."
    msoa_say "  install one first:  msoa install <installer>"
    return 0
  fi
  msoa_say "  $count app(s) to check"
  if [ "$mode" = "dry" ]; then
    msoa_note "dry run: nothing will be downloaded or replaced"
  elif [ "$mode" = "check" ]; then
    msoa_note "check only: report what is available, install nothing"
  fi

  while IFS= read -r app; do
    [ -n "$app" ] || continue
    # A subshell keeps one broken app from stopping the run, and the trap
    # unmounts anything a failed translation left behind.
    ( trap 'msoa_dmg_detach' EXIT INT TERM; msoa_update_app "$app" "$mode" )
    rc=$?
    case "$rc" in
      0)
        if [ "$mode" = "check" ]; then
          available=$((available + 1))
        else
          updated=$((updated + 1))
        fi
        ;;
      3) current=$((current + 1)) ;;
      2) skipped=$((skipped + 1)) ;;
      *) failed=$((failed + 1)) ;;
    esac
  done <"$apps"

  msoa_heading "Summary"
  if [ "$mode" = "check" ]; then
    msoa_field "apps checked" "$count"
    msoa_field "updates available" "$available"
  else
    msoa_field "updated" "$updated"
  fi
  msoa_field "up to date" "$current"
  msoa_field "no update feed" "$skipped"
  msoa_field "failed" "$failed"
  if [ "$failed" -gt 0 ]; then
    return 1
  fi
  return 0
}

# ---------------------------------------------------------------------------
# sysupdate: compatibility table + framework packs
# ---------------------------------------------------------------------------

msoa_cmd_sysupdate() {
  local dry=0 repo ref url tmp table dirs dir f bi minos host arch
  local refreshed=0 scanned=0 adapted=0 fine=0 skipped=0 failed=0 n
  local backup out

  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run | -n) dry=1 ;;
      -*) msoa_die "unknown option: $1 (see: msoa help sysupdate)" ;;
      *) msoa_die "sysupdate takes no arguments" ;;
    esac
    shift
  done
  msoa_require_macos

  repo="${MSOA_REPO:-ciao22king/MSoA}"
  ref="${MSOA_REF:-main}"
  host=$(msoa_os_version)
  arch=$(msoa_host_arch)

  msoa_heading "MSoA sysupdate"
  msoa_field "host" "$(msoa_describe_host)"
  msoa_field "arch" "$arch"

  msoa_step "[1/2] refreshing the framework compatibility table"
  table="$MSOAg_STATE_DIR/frameworks.tsv"
  if [ "$dry" = "1" ]; then
    msoa_note "dry run: would refresh $table from $repo ($ref)"
  elif msoa_net_offline; then
    msoa_note "offline mode (MSOA_OFFLINE=1): keeping the current table"
  else
    tmp=$(msoa_tmpdir)
    url="https://raw.githubusercontent.com/$repo/$ref/data/frameworks.tsv"
    if msoa_net_cached "$url" "$tmp/frameworks.tsv" &&
      awk 'NR <= 5 && (index($0, "\t") || /^#/) { found = 1 } END { exit !found }' \
        "$tmp/frameworks.tsv" 2>/dev/null; then
      case "$MSOAg_NET_CACHE" in
        fresh) msoa_ok "compatibility table is current (cached copy, $repo $ref)" ;;
        revalidated) msoa_ok "compatibility table unchanged upstream (304, cached copy)" ;;
        stale) msoa_warn "network unavailable: using the cached compatibility table" ;;
      esac
      if [ "$MSOAg_NET_MIRRORED" = "1" ]; then
        msoa_note "fetched through the mirror: $MSOAg_NET_VIA"
      fi
      mkdir -p "$MSOAg_STATE_DIR" 2>/dev/null || true
      if cp "$tmp/frameworks.tsv" "$table" 2>/dev/null; then
        n=$(grep -c . "$table" 2>/dev/null)
        case "$n" in '' | *[!0-9]*) n=0 ;; esac
        msoa_ok "compatibility table refreshed from $repo ($n lines)"
        refreshed=1
      else
        msoa_warn "could not write $table"
      fi
    else
      msoa_warn "could not download $url (${MSOAg_NET_ERROR:-no response}); keeping the current table"
    fi
  fi
  [ "$refreshed" = "1" ] || [ "$dry" = "1" ] ||
    msoa_note "table in use: $(msoa_framework_table)"

  msoa_step "[2/2] adapting framework packs to macOS $host"
  if ! msoa_have otool; then
    msoa_warn "otool is missing (xcode-select --install): cannot read deployment targets"
    msoa_field "adapted" "0 (Command Line Tools needed)"
    return 0
  fi
  if ! msoa_have perl; then
    msoa_warn "perl is missing: cannot lower deployment targets"
    msoa_field "adapted" "0 (perl needed)"
    return 0
  fi
  dirs="$MSOAg_FW_DIRS"
  if [ -z "$dirs" ]; then
    msoa_note "no framework packs configured"
  fi
  while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    # shellcheck disable=SC2088 # the literal ~/ prefix is matched on purpose, then expanded by hand
    case "$dir" in
      "~/"*) dir="$HOME/${dir#\~/}" ;;
      "~") dir="$HOME" ;;
    esac
    if [ ! -d "$dir" ]; then
      msoa_note "$dir (not created yet)"
      continue
    fi
    msoa_note "scanning $dir"
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      scanned=$((scanned + 1))
      bi=$(msoa_macho_build_info "$f")
      minos="${bi%%|*}"
      if [ -z "$minos" ]; then
        fine=$((fine + 1))
        continue
      fi
      if msoa_version_ge "$host" "$minos"; then
        fine=$((fine + 1))
        continue
      fi
      if ! msoa_macho_supports_arch "$f" "$arch"; then
        msoa_warn "${f#"$dir"/}: needs macOS $minos and has no $arch slice"
        skipped=$((skipped + 1))
        continue
      fi
      if [ "$dry" = "1" ]; then
        msoa_note "${f#"$dir"/}: would lower macOS $minos -> $host"
        adapted=$((adapted + 1))
        continue
      fi
      backup="$f.msoa-orig"
      [ -f "$backup" ] || cp -p "$f" "$backup" 2>/dev/null || true
      if ! out=$(perl "$MSOAg_LIB/macho-minos.pl" "$f" "$host" 2>&1); then
        msoa_warn "${f#"$dir"/}: could not lower the deployment target: $out"
        failed=$((failed + 1))
        continue
      fi
      case "$out" in
        *'->'*)
          msoa_note "${f#"$dir"/}: macOS $minos -> $host"
          adapted=$((adapted + 1))
          [ -f "$backup" ] && msoa_note "  backup: ${backup#"$dir"/}"
          # Only a file that changed needs a new signature.
          if msoa_have codesign; then
            codesign --force --sign - "$f" >/dev/null 2>&1 ||
              msoa_warn "${f#"$dir"/}: re-signing failed"
          fi
          ;;
        *) fine=$((fine + 1)) ;;
      esac
    done < <(msoa_macho_candidates "$dir")
  done <<EOF
$(printf '%s' "$dirs" | tr ':' '\n')
EOF

  msoa_heading "Summary"
  msoa_field "compatibility table" "$(msoa_framework_table)"
  msoa_field "packs scanned" "$scanned file(s)"
  msoa_field "adapted" "$adapted"
  msoa_field "already compatible" "$fine"
  msoa_field "skipped" "$skipped"
  msoa_field "failed" "$failed"
  if [ "$adapted" -gt 0 ] && [ "$dry" != "1" ]; then
    msoa_note "originals are kept next to each file as *.msoa-orig"
  fi
  [ "$failed" -eq 0 ] || return 1
  return 0
}
