# shellcheck shell=bash
#
# MSoA — the translation pipeline.
#
# Translation is deliberately narrow and honest:
#   1. the launch gates are lowered to your macOS:
#      - LSMinimumSystemVersion, which LaunchServices checks,
#      - the Mach-O minos, which dyld checks before running anything,
#   2. third-party libraries this Mac does not have are rebound to copies you
#      supply in a framework pack,
#   3. the result is re-signed ad-hoc, verified, and rebuilt as a .app or as a
#      fresh .dmg for the target macOS version.
#
# It cannot backport APIs your macOS never shipped. When an app needs a missing
# system framework, MSoA says so instead of pretending it worked.

MSOAg_OPT_TARGET=""
MSOAg_OPT_OUTPUT=""
MSOAg_OPT_FW=""
MSOAg_OPT_FORMAT="auto"
MSOAg_OPT_FORCE=0
MSOAg_OPT_DRY=0
MSOAg_OPT_SIGN=1
MSOAg_OPT_KEEPQ=0
MSOAg_OPT_STRICT=0
MSOAg_OPT_REPLACE=0
MSOAg_OPT_KEEP_SOURCE=0
MSOAg_OPT_OPTIMIZE=0
MSOAg_OPT_NO_OPTIMIZE=0
MSOAg_OPT_JOBS=""
MSOAg_OPT_DESKTOP=""
MSOAg_OPT_FETCH=""
MSOAg_COMMAND="translate"
MSOAg_INPUT=""
MSOAg_JOBS=""
MSOAg_THINNED=0
MSOAg_LAST_OUTPUT=""
MSOAg_LAST_FORMAT=""
MSOAg_PATCHED_PLISTS=0
MSOAg_PATCHED_BINARIES=0
MSOAg_MANIFEST=""
MSOAg_REPAIRED=0
MSOAg_UNRESOLVED=""

msoa_parse_translate_opts() {
  MSOAg_OPT_TARGET=""
  MSOAg_OPT_OUTPUT=""
  MSOAg_OPT_FW=""
  MSOAg_OPT_FORMAT="auto"
  MSOAg_OPT_FORCE=0
  MSOAg_OPT_DRY=0
  MSOAg_OPT_SIGN=1
  MSOAg_OPT_KEEPQ=0
  MSOAg_OPT_STRICT=0
  MSOAg_OPT_REPLACE=0
  MSOAg_OPT_KEEP_SOURCE=0
  MSOAg_OPT_OPTIMIZE=0
  MSOAg_OPT_NO_OPTIMIZE=0
  MSOAg_OPT_JOBS=""
  MSOAg_OPT_DESKTOP=""
  MSOAg_OPT_FETCH=""
  MSOAg_INPUT=""

  while [ $# -gt 0 ]; do
    case "$1" in
      --target)
        shift
        [ $# -gt 0 ] || msoa_die "--target needs a version (e.g. --target 10.15.7)"
        case "$1" in -*) msoa_die "value must not start with -" ;; esac
        MSOAg_OPT_TARGET="$1"
        ;;
      --target=*) MSOAg_OPT_TARGET="${1#*=}"; [ -n "$MSOAg_OPT_TARGET" ] || msoa_die "--target needs a version (e.g. --target 10.15.7)" ;;
      --output | -o)
        shift
        [ $# -gt 0 ] || msoa_die "--output needs a directory"
        case "$1" in -*) msoa_die "value must not start with -" ;; esac
        MSOAg_OPT_OUTPUT="$1"
        ;;
      --output=*) MSOAg_OPT_OUTPUT="${1#*=}"; [ -n "$MSOAg_OPT_OUTPUT" ] || msoa_die "--output needs a directory" ;;
      --frameworks)
        shift
        [ $# -gt 0 ] || msoa_die "--frameworks needs a directory"
        case "$1" in -*) msoa_die "value must not start with -" ;; esac
        MSOAg_OPT_FW="$1"
        ;;
      --frameworks=*) MSOAg_OPT_FW="${1#*=}"; [ -n "$MSOAg_OPT_FW" ] || msoa_die "--frameworks needs a directory" ;;
      --format)
        shift
        [ $# -gt 0 ] || msoa_die "--format needs a value (auto, app or dmg)"
        case "$1" in -*) msoa_die "value must not start with -" ;; esac
        MSOAg_OPT_FORMAT="$1"
        ;;
      --format=*) MSOAg_OPT_FORMAT="${1#*=}" ;;
      --optimize) MSOAg_OPT_OPTIMIZE=1 ;;
      --no-optimize)
        MSOAg_OPT_NO_OPTIMIZE=1
        MSOAg_OPT_OPTIMIZE=0
        ;;
      --jobs)
        shift
        [ $# -gt 0 ] || msoa_die "--jobs needs a number"
        case "$1" in -*) msoa_die "value must not start with -" ;; esac
        MSOAg_OPT_JOBS="$1"
        ;;
      --jobs=*) MSOAg_OPT_JOBS="${1#*=}"; [ -n "$MSOAg_OPT_JOBS" ] || msoa_die "--jobs needs a number" ;;
      --shim) MSOAg_OPT_SHIM=1 ;;
      --no-shim) MSOAg_OPT_SHIM=0 ;;
      --replace) MSOAg_OPT_REPLACE=1 ;;
      --keep-source)
        MSOAg_OPT_KEEP_SOURCE=1
        MSOAg_OPT_REPLACE=0
        ;;
      --desktop) MSOAg_OPT_DESKTOP=1 ;;
      --no-desktop) MSOAg_OPT_DESKTOP=-1 ;;
      --fetch) MSOAg_OPT_FETCH=1 ;;
      --no-fetch) MSOAg_OPT_FETCH=-1 ;;
      --force | -f) MSOAg_OPT_FORCE=1 ;;
      --dry-run | -n) MSOAg_OPT_DRY=1 ;;
      --no-sign) MSOAg_OPT_SIGN=0 ;;
      --keep-quarantine) MSOAg_OPT_KEEPQ=1 ;;
      --strict) MSOAg_OPT_STRICT=1 ;;
      --)
        shift
        while [ $# -gt 0 ]; do
          [ -z "$MSOAg_INPUT" ] || msoa_die "translate takes one input at a time"
          MSOAg_INPUT="$1"
          shift
        done
        break
        ;;
      -*) msoa_die "unknown option: $1 (see: msoa help translate)" ;;
      *)
        [ -z "$MSOAg_INPUT" ] || msoa_die "translate takes one input at a time"
        MSOAg_INPUT="$1"
        ;;
    esac
    shift
  done

  case "$MSOAg_OPT_FORMAT" in
    auto | app | dmg) ;;
    *) msoa_die "--format must be one of: auto, app, dmg" ;;
  esac
  [ -n "$MSOAg_INPUT" ] || msoa_die "usage: msoa translate <app|dmg|zip|pkg> [options]"
}

# --- steps ----------------------------------------------------------------

msoa_patch_min_os() { # <app> <target>
  local app="$1" target="$2" plist min rel backup
  MSOAg_PATCHED_PLISTS=0
  while IFS= read -r plist; do
    [ -n "$plist" ] || continue
    min=$(msoa_plist_get "$plist" LSMinimumSystemVersion)
    if [ -z "$min" ]; then
      msoa_note "$(msoa_bundle_label "$plist"): no LSMinimumSystemVersion, nothing to lower"
      continue
    fi
    if msoa_version_ge "$target" "$min"; then
      msoa_note "$(msoa_bundle_label "$plist"): already allows macOS $min"
      continue
    fi
    # The backup cannot stay next to the plist: a loose file directly in
    # Contents/ is a nested code object codesign refuses to sign, so the bundle
    # would keep a signature over a plist that has changed. It goes under
    # Contents/Resources, mirroring the plist's own relative path.
    rel="${plist#"$app"/}"
    backup="$app/Contents/Resources/msoa-plists/$rel"
    if [ ! -f "$backup" ]; then
      mkdir -p "${backup%/*}" 2>/dev/null || true
      if [ -f "$plist.msoa-orig" ]; then
        mv "$plist.msoa-orig" "$backup" 2>/dev/null ||
          cp -p "$plist.msoa-orig" "$backup" 2>/dev/null || true
      else
        cp -p "$plist" "$backup" 2>/dev/null || true
      fi
    fi
    if [ ! -f "$backup" ]; then
      msoa_warn "could not back up $plist; leaving it untouched"
      continue
    fi
    # A translation made before this moved left a loose backup in Contents/,
    # which is what codesign refuses to sign.
    rm -f "$plist.msoa-orig" 2>/dev/null || true
    msoa_plist_set "$plist" LSMinimumSystemVersion "$target"
    msoa_plist_delete "$plist" LSMinimumSystemVersionByArchitecture
    msoa_note "$(msoa_bundle_label "$plist"): LSMinimumSystemVersion $min -> $target"
    MSOAg_PATCHED_PLISTS=$((MSOAg_PATCHED_PLISTS + 1))
  done < <(msoa_bundle_plists "$app")
  return 0
}

# dyld refuses an image whose LC_BUILD_VERSION minos is newer than the running
# OS, so every Mach-O payload gets its deployment target lowered as well.
msoa_patch_binary_minos() { # <app> <target>
  local app="${1%/}" target="$2" macho bi minos out rel
  MSOAg_PATCHED_BINARIES=0
  # A bundle may hold data under Contents/Resources; a loose file directly in
  # Contents/ is a nested code object that codesign refuses to sign
  # ("code object is not signed at all In subcomponent"). This manifest is data,
  # so it belongs in Resources.
  MSOAg_MANIFEST="$app/Contents/Resources/.msoa-manifest"
  mkdir -p "$app/Contents/Resources" 2>/dev/null || true

  if ! msoa_have perl; then
    msoa_warn "perl is missing: cannot lower the Mach-O minos, dyld may refuse this app"
    return 0
  fi

  while IFS= read -r macho; do
    [ -n "$macho" ] || continue
    bi=$(msoa_macho_build_info "$macho")
    minos="${bi%%|*}"
    [ -n "$minos" ] || continue
    if msoa_version_ge "$target" "$minos"; then
      continue
    fi
    if ! out=$(perl "$MSOAg_LIB/macho-minos.pl" "$macho" "$target" 2>&1); then
      msoa_warn "could not lower the minos of ${macho#"$app"/}: $out"
      continue
    fi
    case "$out" in
      *'->'*)
        rel="${macho#"$app"/}"
        printf 'minos\t%s\t%s\n' "$rel" "$minos" >>"$MSOAg_MANIFEST"
        msoa_note "$rel: minos $minos -> $target"
        MSOAg_PATCHED_BINARIES=$((MSOAg_PATCHED_BINARIES + 1))
        ;;
    esac
  done < <(msoa_macho_list "$app")
  return 0
}

msoa_repair_deps() { # <app>
  local app="${1%/}" macho dep src name tail dst rel newdep
  MSOAg_UNRESOLVED=""
  MSOAg_REPAIRED=0

  if ! msoa_have otool; then
    msoa_warn "otool is missing (run: xcode-select --install); skipping native dependency analysis"
    return 0
  fi

  while IFS= read -r macho; do
    while IFS= read -r dep; do
      [ -n "$dep" ] || continue
      msoa_is_system_dep "$dep" && continue
      msoa_resolve_dep "$macho" "$app" "$dep" >/dev/null && continue

      src=$(msoa_find_framework "$dep") || src=""
      if [ -z "$src" ]; then
        MSOAg_UNRESOLVED="${MSOAg_UNRESOLVED}${dep}  <-  ${macho#"$app"/}
"
        continue
      fi

      rel=$(msoa_relpath "$(dirname "$macho")" "$app/Contents/Frameworks")
      mkdir -p "$app/Contents/Frameworks" 2>/dev/null || true

      case "$src" in
        *.framework)
          name=$(basename "$src")
          dst="$app/Contents/Frameworks/$name"
          if [ ! -d "$dst" ]; then
            ditto "$src" "$dst" || {
              msoa_warn "could not copy $name into the bundle"
              continue
            }
          fi
          case "$dep" in
            *"$name"/*) tail="/${dep#*"$name"/}" ;;
            *) tail="" ;;
          esac
          newdep="@executable_path/$rel/$name$tail"
          ;;
        *)
          name=$(basename "$src")
          dst="$app/Contents/Frameworks/$name"
          if [ ! -f "$dst" ]; then
            ditto "$src" "$dst" || {
              msoa_warn "could not copy $name into the bundle"
              continue
            }
          fi
          newdep="@executable_path/$rel/$name"
          ;;
      esac

      if install_name_tool -change "$dep" "$newdep" "$macho" 2>/dev/null; then
        msoa_ok "rebound $(basename "$dep") -> $newdep"
        MSOAg_REPAIRED=$((MSOAg_REPAIRED + 1))
      else
        msoa_warn "install_name_tool could not rebind $dep in ${macho#"$app"/}"
      fi
    done < <(msoa_macho_deps "$macho")
  done < <(msoa_macho_list "$app")
  MSOAg_UNRESOLVED="${MSOAg_UNRESOLVED%$'\n'}"
  return 0
}

# msoa_dep_name <dep> — "Sparkle.framework" or "libfoo.dylib".
msoa_dep_name() {
  case "$1" in
    *.framework/*) printf '%s\n' "$(printf '%s' "$1" | sed 's#.*/\([^/]*\.framework\)/.*#\1#')" ;;
    *) basename "$1" ;;
  esac
}

# msoa_dep_in_bundle <app> <dep> — the bundle already carries this library.
# Some packages ship their own frameworks, so a missing absolute path is a
# rebinding problem, not something to download.
msoa_dep_in_bundle() {
  local name
  name=$(msoa_dep_name "$2")
  [ -n "$name" ] || return 1
  [ -n "$(find "${1%/}" \( -type d -name "$name" -o -type f -name "$name" \) 2>/dev/null | head -n 1)" ]
}

# ---------------------------------------------------------------------------
# satisfying missing dependencies
# ---------------------------------------------------------------------------

# msoa_fetch_roots <out> — directories a build may already be in.
#
# Homebrew, MacPorts, a folder passed with --frameworks and MSOA_LIBRARY_PATH
# all keep real libraries, so an open-source build the user already installed
# is the fastest answer and needs no network at all. The Homebrew prefix is
# asked once per run: `brew --prefix` is slow and this is only reached when a
# library is actually missing.
msoa_fetch_roots() {
  local out="$1" prefix
  [ -n "$out" ] || return 1
  : >"$out" 2>/dev/null || return 1
  if [ -n "${MSOAg_OPT_FW:-}" ]; then
    printf '%s\n' "$MSOAg_OPT_FW" >>"$out"
  fi
  if [ -n "${MSOA_LIBRARY_PATH:-}" ]; then
    printf '%s\n' "$MSOA_LIBRARY_PATH" | tr ':' '\n' >>"$out"
  fi
  if [ -z "${MSOAg_BREW_PREFIX:-}" ]; then
    MSOAg_BREW_PREFIX="none"
    if msoa_have brew; then
      prefix=$(brew --prefix 2>/dev/null) || prefix=""
      if [ -n "$prefix" ]; then
        MSOAg_BREW_PREFIX="$prefix/opt"
      fi
    fi
  fi
  if [ "$MSOAg_BREW_PREFIX" != "none" ]; then
    printf '%s\n' "$MSOAg_BREW_PREFIX" >>"$out"
  fi
  printf '%s\n' /opt/homebrew/opt /usr/local/opt /opt/local/lib /usr/local/lib >>"$out"
  return 0
}

# msoa_fetch_is_arch <path> <arch> — carries a slice for this Mac.
msoa_fetch_is_arch() {
  local path="$1" arch="$2" f
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if msoa_macho_supports_arch "$f" "$arch"; then
      return 0
    fi
  done <<EOF
$(msoa_macho_list "$path")
EOF
  return 1
}

# msoa_fetch_pack <candidate> <name> <pack> — copy a real build into the pack.
# A fetched or found library gets the same treatment as a downloaded one: its
# deployment target is lowered to this macOS and it is signed ad hoc, so the
# regular repair step picks it up like a library the user supplied.
msoa_fetch_pack() {
  local cand="$1" name="$2" pack="$3" host fw target f
  [ -n "$cand" ] || return 1
  if [ ! -d "$cand" ] && [ ! -f "$cand" ]; then
    return 1
  fi
  host=$(msoa_os_version)
  mkdir -p "$pack" 2>/dev/null || return 1
  case "$cand" in
    *.framework | *.framework/*)
      fw=$(printf '%s' "$cand" | sed 's#\(.*\.framework\).*#\1#')
      rm -rf "${pack:?}/$name" 2>/dev/null || true
      ditto "$fw" "$pack/$name" >/dev/null 2>&1 || return 1
      target="$pack/$name"
      ;;
    *)
      ditto "$cand" "$pack/$(basename "$cand")" >/dev/null 2>&1 || return 1
      target="$pack/$(basename "$cand")"
      ;;
  esac
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if msoa_have perl && [ -r "$MSOAg_LIB/macho-minos.pl" ]; then
      perl "$MSOAg_LIB/macho-minos.pl" "$f" "$host" >/dev/null 2>&1 || true
    fi
    if [ "$MSOAg_OPT_SIGN" = "1" ] && msoa_have codesign; then
      msoa_sign_payload "$f" || return 1
    fi
  done <<EOF
$(msoa_macho_list "$target")
EOF
  return 0
}

# msoa_fetch_local <name> <arch> <pack> — a compatible build already on disk.
msoa_fetch_local() {
  local name="$1" arch="$2" pack="$3" tmp root found
  [ -n "$name" ] || return 1
  tmp=$(msoa_tmpdir)
  msoa_fetch_roots "$tmp/roots" || return 1
  while IFS= read -r root; do
    [ -n "$root" ] || continue
    [ -d "$root" ] || continue
    found=$(find "$root" -maxdepth 3 -name "$name" \( -type f -o -type d \) 2>/dev/null | head -n 1)
    [ -n "$found" ] || continue
    msoa_fetch_is_arch "$found" "$arch" || continue
    if msoa_fetch_pack "$found" "$name" "$pack"; then
      return 0
    fi
  done <"$tmp/roots"
  return 1
}

# msoa_fetch_github <name> <urls> <repos> — release assets to try, first.
#
# Open-source projects publish ready-made builds as GitHub release assets, so
# those are tried before a general web search. The repositories that were found
# are written as "owner/project<TAB>page" so a project that only ships sources
# can still be offered as the open-source way in.
msoa_fetch_github() {
  local name="$1" urls="$2" repos="$3" tmp stem json
  [ -n "$name" ] || return 1
  [ -n "$urls" ] || return 1
  msoa_net_offline && return 0
  : >"$repos" 2>/dev/null || repos=/dev/null
  stem="${name%.dylib}"
  stem="${stem%.framework}"
  [ -n "$stem" ] || return 1
  tmp=$(msoa_tmpdir)
  json="$tmp/repos.json"
  msoa_net_get "https://api.github.com/search/repositories?q=$(msoa_ai_urlencode "$stem")+in:name&sort=stars&per_page=3" "$json" || return 0
  perl -0777 -ne 'while (/"full_name"\s*:\s*"([^"]+)".*?"html_url"\s*:\s*"([^"]+)"/gs) { print "$1\t$2\n" }' "$json" >"$repos" 2>/dev/null || true
  while IFS= read -r repo; do
    [ -n "$repo" ] || continue
    json="$tmp/release.json"
    msoa_net_get "https://api.github.com/repos/$repo/releases/latest" "$json" || continue
    perl -0777 -ne 'while (/"browser_download_url"\s*:\s*"([^"]+)"/g) { print "$1\n" }' "$json" 2>/dev/null >>"$urls"
  done <<EOF
$(cut -f1 "$repos" 2>/dev/null)
EOF
  return 0
}

# msoa_fetch_alternatives <name> <repos> — how to get an open-source build.
#
# When nothing can be downloaded, the project itself is the way in: its source
# builds the same library, and the result is dropped into ~/.msoa/frameworks
# exactly like a downloaded one.
msoa_fetch_alternatives() {
  local name="$1" repos="${2:-}" shown=0 line
  [ -n "$name" ] || return 1
  if [ -r "$repos" ] && [ -s "$repos" ]; then
    msoa_note "open-source projects that build $name:"
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      msoa_note "  $(printf '%s' "$line" | tr '\t' ' ')"
      shown=$((shown + 1))
      if [ "$shown" -ge 3 ]; then
        break
      fi
    done <"$repos"
    if [ "$shown" -gt 0 ]; then
      msoa_note "build one and drop the result in $HOME/.msoa/frameworks (or pass --frameworks DIR)"
    fi
    return 0
  fi
  msoa_note "$name looks vendor-only: ask the vendor for a build, or use an open-source app that does the same job"
  return 0
}

# msoa_fetch_dep <dep> [app] — find a compatible build and add it to the pack.
#
# The order is the cheap one first: the bundle itself, a build already on this
# Mac (Homebrew, MacPorts, --frameworks, MSOA_LIBRARY_PATH), the project's
# GitHub releases, then a general web search. Only https downloads with a
# library/archive extension are considered; every binary is checked for this
# Mac's architecture, its deployment target is lowered to this macOS and it is
# signed ad hoc before it is put in ~/.msoa/frameworks, so the regular repair
# step picks it up like a library the user supplied. When nothing arrives, the
# project itself is offered as the open-source alternative.
msoa_fetch_dep() {
  local dep="$1" app="${2:-}" name base host arch tmp pack url dl x cand fw target macho
  name=$(msoa_dep_name "$dep")
  [ -n "$name" ] || return 1
  base=$(basename "$dep")
  host=$(msoa_os_version)
  arch=$(msoa_host_arch)
  pack="$HOME/.msoa/frameworks"
  tmp=$(msoa_tmpdir)
  x="$tmp/unpacked"

  if [ -n "$app" ] && msoa_dep_in_bundle "$app" "$dep"; then
    msoa_note "$base is already inside the bundle"
    return 1
  fi

  # Cheapest first: a compatible build that is already on this Mac.
  msoa_note "looking for $name on this Mac"
  if msoa_fetch_local "$name" "$arch" "$pack"; then
    msoa_ok "found $name on this Mac; nothing was downloaded"
    return 0
  fi

  : >"$tmp/urls"
  msoa_note "looking for $name in open-source releases"
  msoa_fetch_github "$name" "$tmp/urls" "$tmp/github-repos"

  type msoa_ai_search >/dev/null 2>&1 || {
    msoa_warn "no compatible build of $base was found"
    msoa_fetch_alternatives "$name" "$tmp/github-repos"
    return 1
  }
  type msoa_ai_parse_results >/dev/null 2>&1 || return 1

  if ! msoa_net_offline; then
    msoa_note "looking up $base online"
    if msoa_ai_search "download $name macOS $arch binary" "$tmp/search.html"; then
      msoa_ai_parse_results "$tmp/search.html" | cut -f2 >>"$tmp/urls"
    else
      msoa_warn "no search answer for $base (${MSOAg_NET_ERROR:-offline})"
    fi
  fi

  while IFS= read -r url; do
    [ -n "$url" ] || continue
    case "$url" in https://*) ;; *) continue ;; esac
    case "$url" in
      *.dylib | *.zip | *.ZIP | *.tar.gz | *.tgz | *.tar.xz | *.tar.bz2) ;;
      *) continue ;;
    esac
    dl="$tmp/$(basename "${url%%\?*}")"
    msoa_note "trying $url"
    msoa_net_get "$url" "$dl" || continue
    [ -s "$dl" ] || continue
    rm -rf "$x"
    mkdir -p "$x" 2>/dev/null || continue
    case "$url" in
      *.dylib) cp "$dl" "$x/$base" 2>/dev/null || continue ;;
      *.zip | *.ZIP)
        ditto -x -k "$dl" "$x" >/dev/null 2>&1 ||
          unzip -q -o "$dl" -d "$x" >/dev/null 2>&1 || continue
        ;;
      *.tar.gz | *.tgz) tar -xzf "$dl" -C "$x" >/dev/null 2>&1 || continue ;;
      *.tar.xz) tar -xJf "$dl" -C "$x" >/dev/null 2>&1 || continue ;;
      *.tar.bz2) tar -xjf "$dl" -C "$x" >/dev/null 2>&1 || continue ;;
    esac
    cand=""
    if [ -d "$x" ]; then
      cand=$(find "$x" -type d -name "$name" 2>/dev/null | head -n 1)
      [ -n "$cand" ] || cand=$(find "$x" -type f -name "$base" 2>/dev/null | head -n 1)
    fi
    [ -n "$cand" ] || continue
    # One binary with a slice for this Mac is enough to know the download is
    # the library and not a random file with the right name.
    macho=$(msoa_macho_list "$cand" | while IFS= read -r f; do
      msoa_macho_supports_arch "$f" "$arch" && {
        printf '%s\n' "$f"
        break
      }
    done)
    [ -n "$macho" ] || continue

    mkdir -p "$pack" 2>/dev/null || continue
    case "$cand" in
      *.framework | *.framework/*)
        fw=$(printf '%s' "$cand" | sed 's#\(.*\.framework\).*#\1#')
        rm -rf "${pack:?}/$name" 2>/dev/null || true
        ditto "$fw" "$pack/$name" >/dev/null 2>&1 || continue
        target="$pack/$name"
        ;;
      *)
        ditto "$macho" "$pack/$base" >/dev/null 2>&1 || continue
        target="$pack/$base"
        ;;
    esac
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      if msoa_have perl && [ -r "$MSOAg_LIB/macho-minos.pl" ]; then
        perl "$MSOAg_LIB/macho-minos.pl" "$f" "$host" >/dev/null 2>&1 || true
      fi
      if [ "$MSOAg_OPT_SIGN" = "1" ] && msoa_have codesign; then
        msoa_sign_payload "$f" || return 1
      fi
    done <<EOF
$(msoa_macho_list "$target")
EOF
    msoa_ok "fetched $name into $pack"
    return 0
  done <"$tmp/urls"
  msoa_warn "no compatible build of $base was found online"
  msoa_fetch_alternatives "$name" "$tmp/github-repos"
  return 1
}

# msoa_fix_bundled_frameworks <app> — point copied libraries at themselves.
# A pack build usually carries its build machine's install name; dyld would
# then look outside the bundle. Rewriting the id to @rpath makes the copy
# self-contained, which is what apps fail on after a naive copy.
msoa_fix_bundled_frameworks() {
  local app="${1%/}" dir f id changed=0 sign_failed=0
  dir="$app/Contents/Frameworks"
  [ -d "$dir" ] || return 0
  msoa_have install_name_tool || return 0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    id="@rpath/${f#"$dir"/}"
    if install_name_tool -id "$id" "$f" 2>/dev/null; then
      changed=$((changed + 1))
      if [ "$MSOAg_OPT_SIGN" = "1" ] && msoa_have codesign; then
        msoa_sign_payload "$f" || sign_failed=$((sign_failed + 1))
      fi
    fi
  done <<EOF
$(msoa_macho_list "$dir")
EOF
  [ "$changed" -gt 0 ] && msoa_ok "fixed the install name of $changed bundled librar(ies)"
  if [ "$sign_failed" -gt 0 ]; then
    msoa_warn "$sign_failed rewritten librar(ies) could not be signed again"
    return 1
  fi
  return 0
}

# Thin universal binaries down to the architecture this Mac actually runs.
# Smaller payloads, fewer signatures and less work for dyld.
msoa_thin_to_host() { # <app>
  local app="${1%/}" arch macho archs tmp
  arch=$(msoa_host_arch)
  MSOAg_THINNED=0
  if ! msoa_have lipo; then
    msoa_warn "lipo is missing: --optimize cannot thin universal binaries"
    return 0
  fi
  while IFS= read -r macho; do
    [ -n "$macho" ] || continue
    archs=$(msoa_macho_archs "$macho")
    case "$archs" in
      *' '*) ;;
      *) continue ;;
    esac
    case " $archs " in
      *" $arch "*) ;;
      *) continue ;;
    esac
    tmp="$macho.msoa-thin"
    if lipo -thin "$arch" "$macho" -output "$tmp" >/dev/null 2>&1; then
      if mv "$tmp" "$macho" 2>/dev/null; then
        msoa_note "${macho#"$app"/}: thinned to $arch (was: $archs)"
        MSOAg_THINNED=$((MSOAg_THINNED + 1))
      else
        rm -f "$tmp" 2>/dev/null || true
      fi
    else
      rm -f "$tmp" 2>/dev/null || true
      msoa_warn "could not thin ${macho#"$app"/}"
    fi
  done < <(msoa_macho_list "$app")
  return 0
}

# --- signing ---------------------------------------------------------------
#
# A bundle works only when its signature covers every byte in it. macOS does not
# report that at launch: the kernel kills a process whose signature does not
# verify, and Launch Services then answers
# "LSOpenURLsWithRole() failed with error -10810". The launch error comes after
# the real cause, so this step decides the result.
#
# Three rules make a re-sign of a vendor app survive:
#   1. keep what the old signature carried: the entitlements and the hardened
#      runtime flag. `codesign --force --sign -` starts from nothing, so a helper
#      that needs its JIT entitlement comes out weaker than it went in.
#   2. sign each nested code object once, from the inside out. A framework keeps
#      its code in Versions/<x>/; signing the framework covers that code, so the
#      version binary and the Versions/Current symlink are not separate payloads.
#   3. never drop an error: an unsigned payload inside a signed bundle makes the
#      whole bundle invalid, and that is the state the kernel kills.

# msoa_sign_nested <app> — every nested code object, innermost first.
msoa_sign_nested() { # <app>
  local app="${1%/}"
  # Depth is the number of path components, not the length of the path: a
  # bundle must be signed after everything it contains.
  find "$app" -mindepth 1 -type d \
    \( -name '*.framework' -o -name '*.appex' -o -name '*.xpc' \
    -o -name '*.bundle' -o -name '*.app' \) \
    ! -name 'Current' -print 2>/dev/null |
    awk -F/ '{ print NF "\t" $0 }' |
    sort -rn -k1,1 | cut -f2- | sed '/^$/d'
}

# msoa_sign_payloads <app> — Mach-O files that no nested bundle covers.
# A framework's own binary is signed by signing the framework; signing it here
# as well leaves two signatures over one file.
msoa_sign_payloads() { # <app>
  local app="${1%/}" tmpd
  tmpd=$(msoa_tmpdir)
  msoa_macho_list "$app" >"$tmpd/machos"
  msoa_sign_nested "$app" >"$tmpd/nested"
  awk -v nested="$tmpd/nested" '
    BEGIN { while ((getline line < nested) > 0) { if (line != "") dirs[++n] = line } }
    {
      for (i = 1; i <= n; i++) {
        d = dirs[i]
        if (substr($0, 1, length(d) + 1) == d "/") { next }
      }
      print
    }' "$tmpd/machos"
}

# msoa_sign_capture <app> <items> <dir> — what a re-sign must not lose.
#
# Taken before anything is signed, because once a payload is signed its old
# entitlements are gone. "Signed" is recorded too: --preserve-metadata on code
# that never had a signature is not worth the risk.
msoa_sign_capture() { # <app> <items> <dir>
  local app="${1%/}" items="$2" dir="${3%/}" item rel ent
  : >"$dir/signed"
  : >"$dir/runtime"
  : >"$dir/jit"
  while IFS= read -r item; do
    [ -n "$item" ] || continue
    rel="${item#"$app"/}"
    [ "$item" = "$app" ] && rel="."
    codesign -d --verbose=4 "$item" >/dev/null 2>&1 || continue
    printf '%s\n' "$rel" >>"$dir/signed"
    ent="$dir/entitlements/$rel"
    mkdir -p "${ent%/*}" 2>/dev/null || continue
    if codesign -d --entitlements :- "$item" >"$ent" 2>/dev/null && [ -s "$ent" ]; then
      :
    else
      rm -f "$ent" 2>/dev/null || true
    fi
    if codesign -d --verbose=4 "$item" 2>&1 | grep -q 'flags=.*runtime'; then
      printf '%s\n' "$rel" >>"$dir/runtime"
      if [ -f "$ent" ] && grep -Eq 'com\.apple\.security\.cs\.(allow-jit|allow-unsigned-executable-memory)' "$ent" 2>/dev/null; then
        printf '%s\n' "$rel" >>"$dir/jit"
      fi
    fi
  done <"$items"
}

# msoa_sign_payload <file> — sign one payload that is not a bundle (a fetched
# dylib, a framework binary whose id was rewritten). The answer is kept: an
# unsigned library inside a signed app is the case the kernel kills.
msoa_sign_payload() { # <file>
  local f="$1" out
  if out=$(codesign --force --sign - "$f" 2>&1 >/dev/null); then
    return 0
  fi
  out=$(printf '%s\n' "$out" | grep -v 'replacing existing signature' | head -n 1)
  msoa_warn "codesign could not sign ${f##*/}: ${out:-no answer}"
  return 1
}

# msoa_sign_entitlements <saved-file|""> <out-file> <jit: yes|no> — merge the
# exceptions MSoA needs into the saved entitlements of one payload, so its
# libraries are accepted after the local re-sign. Without codesign and without
# PlistBuddy there is nothing to write to, so the originals stay untouched.
msoa_sign_entitlements() { # <saved-file|""> <out-file> <jit: yes|no>
  local saved="$1" out="$2" jit="$3"
  local added="" key
  if ! msoa_have codesign && [ ! -x /usr/libexec/PlistBuddy ]; then
    msoa_note "entitlements: leaving the original ones untouched (no PlistBuddy here)"
    return 0
  fi
  if [ -n "$saved" ] && [ -s "$saved" ]; then
    cp "$saved" "$out" || return 1
  else
    cat >"$out" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict/>
</plist>
PLIST
  fi
  for key in com.apple.security.cs.disable-library-validation com.apple.security.cs.allow-dyld-environment-variables; do
    if /usr/libexec/PlistBuddy -c "Print :$key" "$out" >/dev/null 2>&1; then
      /usr/libexec/PlistBuddy -c "Set :$key true" "$out" >/dev/null 2>&1 || true
    else
      /usr/libexec/PlistBuddy -c "Add :$key bool true" "$out" >/dev/null 2>&1 || true
    fi
    added="$added $key"
  done
  if [ "$jit" = "yes" ]; then
    for key in com.apple.security.cs.allow-jit com.apple.security.cs.allow-unsigned-executable-memory; do
      if /usr/libexec/PlistBuddy -c "Print :$key" "$out" >/dev/null 2>&1; then
        /usr/libexec/PlistBuddy -c "Set :$key true" "$out" >/dev/null 2>&1 || true
      else
        /usr/libexec/PlistBuddy -c "Add :$key bool true" "$out" >/dev/null 2>&1 || true
      fi
      added="$added $key"
    done
  fi
  msoa_note "entitlements: added${added} to ${out##*/}"
  return 0
}

# msoa_write_translation_report <app> <target> — leave a JSON report inside
# the translated app (Contents/Resources/msoa-translation.json) that says what
# was forced on it: lowered gates, profile blockers, payload count.
#
# It must run after the patches (the counters are final) and before
# msoa_sign_bundle, so the report file is inside the signature.
msoa_write_translation_report() { # <app> <target>
  local app="${1%/}" target="$2" n bid p_class p_blockers p_strategy p_note
  local date resdir outfile
  n=$( { msoa_sign_payloads "$app"; msoa_sign_nested "$app"; } | grep -c . || true )
  bid=$(msoa_plist_get "$(msoa_app_plist "$app")" CFBundleIdentifier)
  # shellcheck disable=SC2034 # fields printed below by name
  IFS='|' read -r p_class p_blockers p_strategy p_note <<EOF
$(msoa_profile_fields "$bid")
EOF
  date=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
  resdir="$app/Contents/Resources"
  mkdir -p "$resdir" 2>/dev/null || true
  outfile="$resdir/msoa-translation.json"
  {
    printf '{\n'
    printf '  "schema": 1,\n'
    printf '  "generator": "msoa %s",\n' "$(msoa_json_escape "$MSOAg_VERSION")"
    printf '  "app": "%s",\n' "$(msoa_json_escape "$(basename "$app")")"
    printf '  "bundleId": "%s",\n' "$(msoa_json_escape "$bid")"
    printf '  "target": "%s",\n' "$(msoa_json_escape "$target")"
    printf '  "date": "%s",\n' "$(msoa_json_escape "$date")"
    printf '  "frameworks": %s,\n' "$(msoa_frameworks_json "$app")"
    if [ -z "$p_class$p_blockers$p_strategy$p_note" ]; then
      printf '  "profile": null,\n'
    else
      printf '  "profile": {"class": "%s", "blockers": "%s", "strategy": "%s", "note": "%s"},\n' \
        "$(msoa_json_escape "$p_class")" "$(msoa_json_escape "$p_blockers")" \
        "$(msoa_json_escape "$p_strategy")" "$(msoa_json_escape "$p_note")"
    fi
    printf '  "plists": %s,\n' "${MSOAg_PATCHED_PLISTS:-0}"
    printf '  "binaries": %s,\n' "${MSOAg_PATCHED_BINARIES:-0}"
    printf '  "payloads": %s\n' "${n:-0}"
    printf '}\n'
  } >"$outfile" || return 0
  msoa_note "translation report: Contents/Resources/msoa-translation.json"
  return 0
}

# msoa_sign_bundle <app> — sign every payload, then the bundle, and say whether
# it worked. --deep is deprecated and picks its own order for nested code, so it
# is not used. A note on stderr with exit 0 is not a failure; a non-zero exit is
# never dropped.
msoa_sign_bundle() { # <app>
  local app="${1%/}" item tmpd meta items notes fails failed=0 err
  if ! msoa_have codesign; then
    msoa_warn "codesign is not available; the bundle is left unsigned"
    return 0
  fi
  tmpd=$(msoa_tmpdir)
  meta="$tmpd/sign-meta"
  items="$tmpd/sign-items"
  mkdir -p "$meta" 2>/dev/null || true
  notes="$tmpd/sign-notes"
  fails="$tmpd/sign-fails"
  : >"$notes"
  : >"$fails"

  # One script: the first line of stderr, and the exit status decides which log
  # it goes to. Nothing here is allowed to swallow a non-zero exit.
  cat >"$tmpd/sign" <<'SIGN'
#!/bin/sh
# $1 is the item; the app, the saved metadata and the two logs come from the
# environment. "replacing existing signature" is a note codesign prints on
# success, so it is dropped: what is kept is the line that explains a failure.
item="$1"
rel=${item#"$MSOAg_SIGN_APP"/}
[ "$item" = "$MSOAg_SIGN_APP" ] && rel="."
# Keep the entitlements and the hardened runtime flag when the old signature had
# them. Without this a Chrome helper loses the entitlement that lets it JIT and
# the kernel kills it before it draws a window.
set -- --force --sign -
if [ -f "$MSOAg_SIGN_META/runtime" ] && grep -Fxq "$rel" "$MSOAg_SIGN_META/runtime"; then
  # The runtime block below adds --preserve-metadata=flags once, with the
  # merged entitlements, so the signed block here only covers non-runtime code.
  if [ -f "$MSOAg_SIGN_META/entitlements/$rel" ]; then
    :
  else
    set -- "$@" --preserve-metadata=entitlements,flags
  fi
elif [ -f "$MSOAg_SIGN_META/signed" ] && grep -Fxq "$rel" "$MSOAg_SIGN_META/signed"; then
  if [ -f "$MSOAg_SIGN_META/entitlements/$rel" ]; then
    set -- "$@" --preserve-metadata=flags --entitlements "$MSOAg_SIGN_META/entitlements/$rel"
  else
    set -- "$@" --preserve-metadata=entitlements,flags
  fi
fi
if [ -f "$MSOAg_SIGN_META/runtime" ] && grep -Fxq "$rel" "$MSOAg_SIGN_META/runtime"; then
  # The runtime flags stay, but the entitlements gain the exceptions MSoA needs
  # for its own libraries. No PlistBuddy means the saved file is passed through.
  ent_file="$MSOAg_SIGN_META/entitlements/$rel"
  merged="$MSOAg_SIGN_META/msoa-entitlements/$rel"
  mkdir -p "${merged%/*}" 2>/dev/null || true
  jit="no"
  if [ -f "$MSOAg_SIGN_META/jit" ] && grep -Fxq "$rel" "$MSOAg_SIGN_META/jit"; then
    jit="yes"
  fi
  if ! msoa_sign_entitlements "$ent_file" "$merged" "$jit"; then
    printf '%s\t%s\n' "$rel" "could not build the merged entitlements" >>"$MSOAg_SIGN_NOTES"
  fi
  if [ -s "$merged" ]; then
    ent_file="$merged"
  fi
  set -- "$@" --options runtime --preserve-metadata=flags --entitlements "$ent_file"
fi
err=$(codesign "$@" "$item" 2>&1 >/dev/null)
status=$?
[ -n "$err" ] && err=$(printf '%s\n' "$err" | grep -v 'replacing existing signature' | head -n 3 | tr '\n' ' ')
if [ "$status" -eq 0 ]; then
  [ -z "$err" ] && exit 0
  printf '%s\t%s\n' "$rel" "$err" >>"$MSOAg_SIGN_NOTES"
  exit 0
fi
printf '%s\t%s\n' "$rel" "$err" >>"$MSOAg_SIGN_FAILS"
exit 1
SIGN

  MSOAg_SIGN_APP="$app"
  MSOAg_SIGN_NOTES="$notes"
  MSOAg_SIGN_FAILS="$fails"
  MSOAg_SIGN_META="$meta"
  export MSOAg_SIGN_APP MSOAg_SIGN_NOTES MSOAg_SIGN_FAILS MSOAg_SIGN_META

  # Order: loose payloads, then nested bundles from the inside out, then the
  # bundle. Serial on purpose: signing a payload while codesign reads the bundle
  # around it is what produces "code object is not signed at all".
  : >"$items"
  msoa_sign_payloads "$app" >>"$items"
  msoa_sign_nested "$app" >>"$items"
  printf '%s\n' "$app" >>"$items"
  msoa_sign_capture "$app" "$items" "$meta"
  while IFS= read -r item; do
    [ -n "$item" ] || continue
    sh "$tmpd/sign" "$item" || true
  done <"$items"

  unset MSOAg_SIGN_APP MSOAg_SIGN_NOTES MSOAg_SIGN_FAILS MSOAg_SIGN_META
  if [ -s "$notes" ]; then
    while IFS=$'\t' read -r item err; do
      [ -n "$item" ] || continue
      msoa_note "codesign said ($item): $err"
    done <"$notes"
  fi
  if [ -s "$fails" ]; then
    while IFS=$'\t' read -r item err; do
      [ -n "$item" ] || continue
      if [ -n "$err" ]; then
        msoa_warn "codesign failed: $item: $err"
      else
        msoa_warn "codesign failed: $item"
      fi
    done <"$fails"
    failed=$(grep -c . "$fails")
    msoa_warn "$failed payload(s) could not be signed"
    return 1
  fi
  return 0
}

msoa_verify_bundle() { # <app>
  local app="${1%/}" out ent line
  if ! msoa_have codesign; then
    msoa_note "codesign is not available: skipping signature verification"
    return 0
  fi
  if out=$(codesign --verify --deep --strict "$app" 2>&1); then
    msoa_ok "the signature verifies"
    ent=$(codesign -d --entitlements :- "$app" 2>/dev/null || true)
    line="runtime exceptions: disable-library-validation, allow-dyld-environment-variables"
    case "$ent" in
      *allow-jit*) line="$line, allow-jit" ;;
    esac
    msoa_note "$line"
    return 0
  fi
  msoa_warn "signature verification failed: ${out%%$'\n'*}"
  msoa_warn "the signature does not verify: the app would be killed at launch"
  msoa_warn "the -10810 error from Launch Services comes after that; it is not the cause"
  return 1
}

# Remove the original, higher-version artifact once the translated one exists.
msoa_replace_source() { # <input> <output>
  local input="$1" output="$2" abs_in abs_out

  abs_in=$(msoa_abspath "$input")
  abs_out=$(msoa_abspath "$output")

  case "$abs_in" in
    "" | "/" | "/System" | /System/* | /usr | /usr/* | /bin | /bin/* | /sbin | /sbin/*)
      msoa_warn "not deleting $abs_in: that is a system location"
      return 1
      ;;
  esac
  if [ "$abs_in" = "$abs_out" ]; then
    msoa_warn "not deleting $abs_in: it is the translated output"
    return 1
  fi
  case "$abs_out" in
    "$abs_in"/*)
      msoa_warn "not deleting $abs_in: it contains the output"
      return 1
      ;;
  esac
  case "$abs_in" in
    "$abs_out"/*)
      msoa_warn "not deleting $abs_in: it is inside the output"
      return 1
      ;;
  esac
  if [ ! -e "$abs_in" ]; then
    msoa_note "the original is already gone: $abs_in"
    return 0
  fi

  if [ -d "$abs_in" ] && [ -n "$abs_in" ]; then
    if rm -rf "$abs_in"; then
      msoa_ok "deleted the original app: $abs_in"
      return 0
    fi
  else
    if rm -f "$abs_in"; then
      msoa_ok "deleted the original: $abs_in"
      return 0
    fi
  fi
  msoa_warn "could not delete $abs_in (permissions?)"
  return 1
}

# msoa_discard_copy <dest> [<previous>] — leave no half-made app behind.
#
# A copy whose signature does not verify is worse than no copy: the kernel kills
# it at launch and the user sees a launch error, not a signing error. The copy
# that was in place, if any, goes back.
msoa_discard_copy() { # <dest> [<previous>]
  local dest="${1%/}" previous="${2:-}"
  if [ -n "$previous" ] && [ -d "$previous" ]; then
    rm -rf "$dest" 2>/dev/null || true
    if mv "$previous" "$dest" 2>/dev/null; then
      msoa_ok "the app that was in place is back: $dest"
      return 0
    fi
    msoa_warn "could not put back the app that was in place: $previous"
    return 1
  fi
  if [ -e "$dest" ]; then
    if rm -rf "$dest" 2>/dev/null; then
      msoa_ok "the copy that could not be signed was removed: $dest"
      return 0
    fi
    msoa_warn "could not remove the broken copy: $dest"
    return 1
  fi
  return 0
}

msoa_register_app() {
  local lsr="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
  if [ -x "$lsr" ]; then
    if "$lsr" -f "$1" >/dev/null 2>&1; then
      msoa_ok "registered with LaunchServices"
    fi
  fi
  return 0
}

# --- the pipeline ---------------------------------------------------------

msoa_translate() {
  local input="$1" host target app outdir format base work
  local dest_app final_out volname verdict can_replace=0 dest_backup="" sign_failed=0
  local dep depsfile fetched tried

  msoa_require_macos
  host=$(msoa_os_version)
  target=$(msoa_normalize_version "${MSOAg_OPT_TARGET:-$host}")
  [ -n "$target" ] || msoa_die "cannot determine the target macOS version"

  MSOAg_FW_DIRS="$MSOAg_FW_BASE"
  if [ -n "$MSOAg_OPT_FW" ]; then
    MSOAg_FW_DIRS="$MSOAg_OPT_FW:$MSOAg_FW_BASE"
  fi

  format="$MSOAg_OPT_FORMAT"
  if [ "$format" = "auto" ]; then
    case "$input" in
      *.dmg | *.DMG) format="dmg" ;;
      *) format="app" ;;
    esac
  fi

  msoa_hw_load
  MSOAg_JOBS="${MSOAg_OPT_JOBS:-$(msoa_hw_jobs)}"
  case "$MSOAg_JOBS" in '' | *[!0-9]*) msoa_die "--jobs must be a positive number" ;; esac
  [ "$MSOAg_JOBS" -ge 1 ] 2>/dev/null || msoa_die "--jobs must be at least 1"

  msoa_report_begin "$input"

  msoa_heading "MSoA translate"
  msoa_field "host" "$(msoa_describe_host)"
  msoa_field "machine" "${HW_MODEL:-unknown} (${HW_CHIP:-unknown}, $HW_CORES cores, $HW_RAM_GB GB)"
  msoa_field "workers" "$MSOAg_JOBS"
  msoa_field "input" "$input"
  msoa_field "target" "macOS $target"
  msoa_field "format" "$format"
  if [ "$(msoa_vercmp "$target" "$host")" = "1" ]; then
    msoa_warn "target macOS $target is newer than this Mac (macOS $host): the result will not launch here"
  fi

  msoa_step "[1/8] staging input"
  if ! msoa_stage_input "$input"; then
    msoa_report_end "failed: staging"
    exit 1
  fi
  app="$MSOAg_STAGE_APP"
  [ -n "$app" ] || msoa_die "no .app bundle found in the input"
  msoa_ok "bundle: $app"

  msoa_profile_summary "$app"

  msoa_step "[2/8] analysing bundle"
  msoa_analyze "$app"
  if [ "$AN_ANALYZED" != "1" ]; then
    msoa_report_end "failed: unreadable bundle"
    msoa_die "this is not a readable macOS app bundle: $app"
  fi
  msoa_print_analysis 1

  if [ "$AN_ARCH_OK" != "1" ]; then
    msoa_report_end "failed: architecture"
    msoa_die "cannot run on $(msoa_host_arch): $AN_ARCH_REASON"
  fi
  if [ -n "$AN_ARCH_REASON" ]; then
    msoa_note "$AN_ARCH_REASON"
  fi

  outdir="${MSOAg_OPT_OUTPUT:-$MSOAg_DEFAULT_OUTPUT}"
  # shellcheck disable=SC2088 # the literal ~/ prefix is matched on purpose, then expanded by hand
  case "$outdir" in
    "~/"*) outdir="$HOME/${outdir#\~/}" ;;
    "~") outdir="$HOME" ;;
  esac
  base=$(basename "$app" .app)
  base=$(printf '%s' "$base" | tr -d ':')

  if [ "$format" = "dmg" ]; then
    work=$(msoa_tmpdir)
    dest_app="$work/$(basename "$app")"
    final_out="$outdir/$base-macOS-$target.dmg"
    volname="$base $target"
  else
    dest_app="$outdir/$(basename "$app")"
    final_out="$dest_app"
    volname="$base"
  fi
  msoa_field "output" "$final_out"

  if [ "$MSOAg_OPT_DRY" = "1" ]; then
    msoa_say ""
    msoa_note "dry run: nothing was written"
    msoa_note "would lower both gates to macOS $target, re-sign ad-hoc and write a $format"
    if [ -n "$AN_DEPS_MISSING" ]; then
      msoa_note "$(printf '%s' "$AN_DEPS_MISSING" | grep -c .) missing third-party dependency(ies) would need a framework pack"
    fi
    msoa_report_end "dry-run"
    return 0
  fi

  if [ "$format" = "app" ] && [ "$(msoa_abspath "$dest_app")" = "$(msoa_abspath "$app")" ]; then
    msoa_report_end "failed: output equals input"
    msoa_die "the translated copy would overwrite the original; choose another --output"
  fi

  if [ -e "$final_out" ] && [ "$MSOAg_OPT_FORCE" != "1" ]; then
    msoa_report_end "failed: output exists"
    msoa_die "already exists: $final_out (use --force to replace it)"
  fi

  msoa_step "[3/8] copying bundle"
  msoa_hw_check_space "$app" || true
  mkdir -p "$(dirname "$dest_app")" || msoa_die "cannot create $(dirname "$dest_app")"
  # What is in place stays in place until the new copy verifies: if the signature
  # does not hold, the old app comes back instead of a broken one.
  if [ -e "$dest_app" ]; then
    dest_backup="$dest_app.msoa-previous"
    [ -n "$dest_backup" ] && rm -rf "$dest_backup" 2>/dev/null || true
    if ! mv "$dest_app" "$dest_backup" 2>/dev/null; then
      msoa_report_end "failed: output"
      msoa_die "could not move the copy in place aside: $dest_app"
    fi
    msoa_note "the copy in place was moved aside until the new one verifies: $dest_backup"
  fi
  if ! ditto "$app" "$dest_app"; then
    msoa_discard_copy "$dest_app" "$dest_backup"
    msoa_report_end "failed: copy"
    msoa_die "copy failed: ditto \"$app\" \"$dest_app\""
  fi
  msoa_ok "copied the bundle"

  if [ "$MSOAg_OPT_OPTIMIZE" = "1" ]; then
    msoa_thin_to_host "$dest_app"
    if [ "$MSOAg_THINNED" -gt 0 ]; then
      msoa_ok "optimised: $MSOAg_THINNED universal payload(s) thinned to $(msoa_host_arch)"
    else
      msoa_note "optimise: nothing needed thinning for $(msoa_host_arch)"
    fi
  fi

  msoa_step "[4/8] lowering the launch gates"
  : >"$dest_app/Contents/Resources/.msoa-manifest" 2>/dev/null || true
  msoa_patch_min_os "$dest_app" "$target"
  msoa_patch_binary_minos "$dest_app" "$target"
  if [ ! -s "$dest_app/Contents/Resources/.msoa-manifest" ]; then
    rm -f "$dest_app/Contents/Resources/.msoa-manifest" 2>/dev/null || true
    rm -f "$dest_app/Contents/.msoa-manifest" 2>/dev/null || true
  fi
  if [ "$MSOAg_PATCHED_PLISTS" -gt 0 ] || [ "$MSOAg_PATCHED_BINARIES" -gt 0 ]; then
    msoa_ok "lowered $MSOAg_PATCHED_PLISTS Info.plist gate(s) and $MSOAg_PATCHED_BINARIES Mach-O payload(s) to macOS $target"
  else
    msoa_ok "nothing to lower: this app already targets macOS $target or older"
  fi

  msoa_step "[5/8] repairing native dependencies"
  msoa_repair_deps "$dest_app"

  # Install does the whole job: when a third-party library is missing, look for
  # a compatible build online, adapt it to this Mac and try the repair again.
  # A build that is already on this Mac is found offline too: only the web
  # stages of the fetch need a network.
  if [ -n "$MSOAg_UNRESOLVED" ] && [ "$MSOAg_OPT_FETCH" = "1" ]; then
    msoa_step "[5b/8] resolving missing dependencies"
    depsfile=$(msoa_tmpdir)/deps
    printf '%s\n' "$MSOAg_UNRESOLVED" | sed 's/  <-  .*//' | sort -u >"$depsfile"
    fetched=0
    tried=0
    while IFS= read -r dep; do
      [ -n "$dep" ] || continue
      tried=$((tried + 1))
      if msoa_fetch_dep "$dep" "$dest_app"; then
        fetched=$((fetched + 1))
      fi
    done <"$depsfile"
    if [ "$fetched" -gt 0 ]; then
      msoa_note "$fetched of $tried fetched: rebinding what arrived"
      msoa_repair_deps "$dest_app"
    fi
  fi
  if [ "$MSOAg_REPAIRED" -gt 0 ]; then
    msoa_fix_bundled_frameworks "$dest_app"
  fi

  if [ -n "$MSOAg_UNRESOLVED" ]; then
    msoa_warn "dependencies still missing ($(printf '%s' "$MSOAg_UNRESOLVED" | grep -c .)):"
    printf '%s' "$MSOAg_UNRESOLVED" | while IFS= read -r line; do
      [ -n "$line" ] || continue
      msoa_note "$line"
    done
    msoa_note "add those libraries to ~/.msoa/frameworks or pass --frameworks DIR"
    if [ "$MSOAg_OPT_STRICT" = "1" ]; then
      msoa_report_end "failed: missing dependencies"
      msoa_die "strict mode: unresolved dependencies"
    fi
  else
    msoa_ok "every third-party dependency resolves (${MSOAg_REPAIRED} rebound)"
  fi

  # The expert move: stand in for system libraries this macOS never shipped so
  # the app starts instead of dying at load time. Opt-in, and always announced.
  if [ "$MSOAg_OPT_SHIM" = "1" ]; then
    msoa_step "[5b/8] shimming system libraries this macOS does not have"
    msoa_shim_apply "$dest_app" "$target" "0" || msoa_warn "the shim could not be applied"
  fi

  # Third-party steps run here on purpose: after MSoA has patched the bundle and
  # before it signs it, so whatever a plugin changes is covered by the signature
  # MSoA applies next.
  if [ -f "$(msoa_plugins_file)" ]; then
    msoa_step "[5c/8] third-party plugins"
    msoa_plugins_run "post-translate" "$dest_app" "$input"
  fi

  msoa_write_translation_report "$dest_app" "$target"

  msoa_step "[6/8] re-signing"
  if [ "$MSOAg_OPT_SIGN" = "1" ]; then
    if msoa_sign_bundle "$dest_app"; then
      msoa_ok "ad-hoc signature applied"
    else
      sign_failed=1
      msoa_warn "the signature is incomplete: some payloads could not be signed"
    fi
  else
    msoa_warn "signing skipped (--no-sign): macOS may refuse to launch the modified app"
  fi

  if [ "$MSOAg_OPT_KEEPQ" != "1" ] && msoa_have xattr; then
    xattr -dr com.apple.quarantine "$dest_app" 2>/dev/null || true
    msoa_ok "quarantine flag cleared"
  fi

  msoa_step "[7/8] verifying the result"
  if [ "$MSOAg_OPT_SIGN" = "1" ]; then
    if msoa_verify_bundle "$dest_app"; then
      can_replace=1
    else
      # A signature that does not verify has one outcome: the kernel kills the
      # app. Claiming success here is how an app was left in /Applications in a
      # state the user could do nothing with.
      if [ "$sign_failed" = "1" ]; then
        msoa_err "codesign failed on the payloads listed above"
      fi
      msoa_err "the translated copy is not installed: it would be killed at launch"
      msoa_discard_copy "$dest_app" "$dest_backup"
      msoa_report_end "failed: signature"
      exit 1
    fi
  else
    msoa_note "verification skipped (--no-sign)"
  fi

  msoa_step "[8/8] packaging and finishing"
  if [ "$format" = "dmg" ]; then
    msoa_dmg_create "$dest_app" "$final_out" "$volname" ||
      msoa_die "could not build $final_out"
    MSOAg_LAST_OUTPUT="$final_out"
  else
    MSOAg_LAST_OUTPUT="$dest_app"
    msoa_register_app "$dest_app"
  fi
  MSOAg_LAST_FORMAT="$format"
  if [ "${MSOAg_STAGE_SCRIPTS:-}" ]; then
    msoa_stage_pkg_scripts "$MSOAg_LAST_OUTPUT" ||
      msoa_warn "could not copy the package's install scripts next to the output"
  fi
  if [ "$format" = "app" ]; then
    msoa_registry_record "$MSOAg_LAST_OUTPUT"
  fi

  # The new copy verified: the one that was in place is no longer needed.
  if [ -n "$dest_backup" ] && [ -d "$dest_backup" ]; then
    rm -rf "$dest_backup" 2>/dev/null ||
      msoa_warn "could not remove the previous copy: $dest_backup"
  fi

  if [ "$MSOAg_OPT_REPLACE" = "1" ]; then
    if [ "$can_replace" = "1" ]; then
      msoa_dmg_detach
      if ! msoa_replace_source "$input" "$final_out"; then
        msoa_note "the original was kept; remove it yourself if you want only the translated copy"
      fi
    else
      msoa_warn "the original is kept: the translated copy did not verify"
    fi
  fi

  verdict=$(msoa_verdict)
  msoa_report_end "translated"

  msoa_heading "Result"
  msoa_field "translated" "$MSOAg_LAST_OUTPUT"
  msoa_field "format" "$MSOAg_LAST_FORMAT"
  msoa_field "target" "macOS $target"
  msoa_field "workers" "$MSOAg_JOBS"
  if [ "$MSOAg_OPT_OPTIMIZE" = "1" ] && [ "$MSOAg_THINNED" -gt 0 ]; then
    msoa_field "optimised" "$MSOAg_THINNED payload(s) thinned to $(msoa_host_arch)"
  fi
  if [ "$format" = "app" ]; then
    msoa_field "translation report" "$dest_app/Contents/Resources/msoa-translation.json"
  else
    msoa_field "translation report" "Contents/Resources/msoa-translation.json (inside $MSOAg_LAST_OUTPUT)"
  fi
  [ -n "$MSOAg_LAST_REPORT" ] && msoa_field "report" "$MSOAg_LAST_REPORT"
  msoa_say ""
  if [ "$MSOAg_OPT_REPLACE" != "1" ]; then
    msoa_say "  The original is still there: add --replace to keep only the translated copy."
  fi
  if [ "$MSOAg_COMMAND" = "translate" ]; then
    msoa_say "  One command does the whole job:  msoa install <input>"
    msoa_say "  (lowers the gates, optimises for this Mac, installs, drops the installer)"
  fi
  if [ "$MSOAg_COMMAND" != "update" ]; then
    msoa_say "  Launch it with:  open \"$MSOAg_LAST_OUTPUT\""
  fi
  if [ -n "$MSOAg_UNRESOLVED" ]; then
    msoa_say "  It may still fail to launch: unresolved libraries are listed above."
  elif [ "$verdict" = "ready" ] || [ "$verdict" = "needs-translation" ]; then
    msoa_say "  If it crashes anyway, this Mac is missing an API the app uses."
    msoa_say "  That is a hard limit of translation, not a bug: run msoa inspect for details."
  fi
  if [ "$format" = "app" ] && [ "$MSOAg_COMMAND" != "update" ]; then
    msoa_say "  Undo the changes with:  msoa revert \"$MSOAg_LAST_OUTPUT\""
  fi
  return 0
}

msoa_cmd_translate() {
  msoa_parse_translate_opts "$@"
  msoa_require_macos
  MSOAg_COMMAND="translate"
  msoa_translate "$MSOAg_INPUT"
}

msoa_cmd_install() {
  msoa_parse_translate_opts "$@"
  msoa_require_macos
  MSOAg_COMMAND="install"
  # One command does everything: it fetches missing libraries and leaves a
  # desktop icon, unless the user opts out.
  [ -n "$MSOAg_OPT_FETCH" ] || MSOAg_OPT_FETCH=1
  if [ "$MSOAg_OPT_FORMAT" = "dmg" ]; then
    msoa_note "install always places an .app; ignoring --format dmg"
  fi
  MSOAg_OPT_FORMAT="app"
  if [ -z "$MSOAg_OPT_OUTPUT" ]; then
    if [ -w /Applications ]; then
      MSOAg_OPT_OUTPUT="/Applications"
    else
      MSOAg_OPT_OUTPUT="$HOME/Applications"
    fi
  fi
  # Installing means: keep the installed app, drop the installer, and hand the
  # user an app tuned to this machine. No extra command needed.
  [ "$MSOAg_OPT_NO_OPTIMIZE" = "1" ] || MSOAg_OPT_OPTIMIZE=1
  [ "$MSOAg_OPT_KEEP_SOURCE" = "1" ] || MSOAg_OPT_REPLACE=1
  msoa_translate "$MSOAg_INPUT"
  if [ "$MSOAg_OPT_DRY" = "1" ]; then
    return 0
  fi
  msoa_note "installed at: $MSOAg_LAST_OUTPUT"
  if [ "$MSOAg_OPT_DESKTOP" != "-1" ]; then
    msoa_desktop_link "$MSOAg_LAST_OUTPUT"
  fi
  [ "$MSOAg_OPT_OPTIMIZE" = "1" ] || msoa_note "optimisation skipped (--no-optimize)"
  if [ "$MSOAg_OPT_KEEP_SOURCE" = "1" ]; then
    msoa_note "installer kept: $MSOAg_INPUT"
  elif [ -e "$(msoa_abspath "$MSOAg_INPUT")" ]; then
    msoa_warn "the installer is still there: $MSOAg_INPUT"
  else
    msoa_note "installer dropped: only the translated app is left"
  fi
  msoa_note "press Cmd+Space and type \"$(basename "$MSOAg_LAST_OUTPUT" .app)\""
}

msoa_cmd_run() {
  msoa_parse_translate_opts "$@"
  msoa_require_macos
  MSOAg_COMMAND="run"
  if [ "$MSOAg_OPT_FORMAT" = "dmg" ]; then
    msoa_note "run launches an .app; ignoring --format dmg"
  fi
  MSOAg_OPT_FORMAT="app"
  [ "$MSOAg_OPT_NO_OPTIMIZE" = "1" ] || MSOAg_OPT_OPTIMIZE=1
  msoa_translate "$MSOAg_INPUT"
  if [ "$MSOAg_OPT_DRY" = "1" ]; then
    return 0
  fi
  msoa_say ""
  msoa_say "  opening $MSOAg_LAST_OUTPUT"
  open "$MSOAg_LAST_OUTPUT" || msoa_warn "open failed; launch it from Finder instead"
}

msoa_cmd_revert() {
  local app="" plist orig restored=0 manifest kind rel old store backup
  while [ $# -gt 0 ]; do
    case "$1" in
      --)
        shift
        while [ $# -gt 0 ]; do
          [ -z "$app" ] || msoa_die "revert takes one app at a time"
          app="$1"
          shift
        done
        break
        ;;
      -*)
        msoa_die "unknown option: $1" ;;
      *)
        [ -z "$app" ] || msoa_die "revert takes one app at a time"
        app="$1"
        ;;
    esac
    shift
  done
  [ -n "$app" ] || msoa_die "usage: msoa revert <app>"
  msoa_is_app_bundle "$app" || msoa_die "not an app bundle: $app"
  app=$(msoa_abspath "$app")

  while IFS= read -r orig; do
    [ -n "$orig" ] || continue
    plist="${orig%.msoa-orig}"
    if cp -p "$orig" "$plist"; then
      rm -f "$orig"
      restored=$((restored + 1))
      msoa_ok "restored $(msoa_bundle_label "$plist")/Info.plist"
    fi
  done < <(find "$app" -type f -name 'Info.plist.msoa-orig' 2>/dev/null)

  # Where translations keep the plists they lowered, one file per plist, under
  # the path it came from.
  store="$app/Contents/Resources/msoa-plists"
  while IFS= read -r backup; do
    [ -n "$backup" ] || continue
    rel="${backup#"$store"/}"
    plist="$app/$rel"
    if [ -f "$plist" ] && cp -p "$backup" "$plist" 2>/dev/null; then
      rm -f "$backup"
      restored=$((restored + 1))
      msoa_ok "restored $rel"
    else
      msoa_warn "could not restore $rel from $backup"
    fi
  done < <(find "$store" -type f 2>/dev/null)
  if [ -d "$store" ]; then
    find "$store" -type d -empty -delete 2>/dev/null || true
    rmdir "$store" 2>/dev/null || true
  fi

  manifest="$app/Contents/Resources/.msoa-manifest"
  [ -f "$manifest" ] || manifest="$app/Contents/.msoa-manifest"
  if [ -f "$manifest" ] && msoa_have perl; then
    while IFS=$'\t' read -r kind rel old || [ -n "$kind" ]; do
      [ "$kind" = "minos" ] || continue
      [ -n "$rel" ] && [ -n "$old" ] || continue
      if perl "$MSOAg_LIB/macho-minos.pl" "$app/$rel" "$old" --set >/dev/null 2>&1; then
        restored=$((restored + 1))
        msoa_ok "restored minos of $rel to $old"
      else
        msoa_warn "could not restore the minos of $rel"
      fi
    done <"$manifest"
    rm -f "$manifest"
  fi

  # A shim is part of what MSoA did to this bundle, so revert undoes it too:
  # the load commands go back and the stub dylibs, record and manifest go away.
  if [ -f "$app/Contents/Resources/.msoa-shim" ] ||
     [ -f "$app/Contents/.msoa-shim" ]; then
    msoa_step "removing the compatibility shim"
    _shim_marker="$(msoa_shim_record_path "$app")"
    if [ -f "$_shim_marker" ] && grep -q '^library' "$_shim_marker" 2>/dev/null; then
      if msoa_cmd_revert_shim "$app" >/dev/null 2>&1; then
        restored=$((restored + 1))
      else
        msoa_warn "could not remove the shim (try: msoa revert-shim \"$app\")"
      fi
    else
      msoa_cmd_revert_shim "$app" >/dev/null 2>&1 || true
      msoa_note "no shim load commands to restore"
    fi
  fi

  if [ "$restored" -gt 0 ]; then
    if msoa_sign_bundle "$app"; then
      msoa_ok "re-signed after restore"
    else
      msoa_warn "the app was restored but its signature is incomplete"
    fi
    # The vendor's original signature cannot be put back: revert restores the
    # plists and the minos, not Google's certificate. If the ad-hoc signature
    # does not verify either, the honest answer is a reinstall.
    if ! msoa_verify_bundle "$app"; then
      msoa_warn "the original signature cannot be restored: reinstall the app from the vendor"
      return 1
    fi
  else
    msoa_note "no MSoA changes found in $app"
  fi
}
