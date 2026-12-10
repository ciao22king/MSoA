# shellcheck shell=bash
#
# MSoA — analysis, scan and inspect.

AN_APP=""
AN_NAME=""
AN_ID=""
AN_VERSION=""
AN_BUILD=""
AN_MIN_OS=""
AN_MIN_OS_SOURCE=""
AN_MIN_BY_ARCH=0
AN_EXE=""
AN_EXE_MINOS=""
AN_EXE_SDK=""
AN_REQUIRED=""
AN_ARCHS=""
AN_ARCH_OK=1
AN_ARCH_REASON=""
AN_MACHO_COUNT=0
AN_DEPS_MISSING=""
AN_ADVISORY=""
AN_ANALYZED=0
AN_SIGNED=""
AN_HARDENING=""
AN_NEEDS_METAL=0

msoa_field() {
  printf '  %-14s %s\n' "$1" "$2"
  msoa_log "  $1: $2"
}

# msoa_hardening_line <app> — is this app hardened, and does it validate libraries?
#
# This is the case a re-sign can still lose. msoa_sign_bundle keeps the
# entitlements and the runtime flag, but library validation demands that every
# library an app loads is signed by the same team as the app, and an ad-hoc
# signature has no team. Saying it before the launch is the difference between
# "it runs" and a kernel kill the user cannot explain.
#
# Since 0142357 `msoa translate` adds the entitlement
# com.apple.security.cs.disable-library-validation to the re-signed copy, so
# this limit is about the original app, not about the translated copy: the
# copy carries the exception and loads MSoA's own libraries.
msoa_hardening_line() { # <app>
  local app="${1%/}" p out runtime=no libval=off tmpd
  [ -n "$app" ] || return 0
  msoa_have codesign || return 0
  tmpd=$(msoa_tmpdir)
  {
    printf '%s\n' "$app"
    find "$app" -mindepth 1 -type d \
      \( -name '*.app' -o -name '*.appex' -o -name '*.xpc' \) 2>/dev/null
  } >"$tmpd/bundles"
  # A helper with the runtime is enough: it is the process that gets killed.
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    out=$(codesign -d --verbose=4 "$p" 2>&1)
    case "$out" in *'(runtime)'*) runtime=yes ;; esac
  done <"$tmpd/bundles"
  if [ "$runtime" = "no" ]; then
    printf 'hardened runtime: no'
    return 0
  fi
  # Library validation is on unless the main app opts out of it.
  out=$(codesign -d --entitlements :- "$app" 2>/dev/null)
  case "$out" in
    *disable-library-validation*) libval=off ;;
    *) libval=on ;;
  esac
  printf 'hardened runtime: yes; library validation: %s' "$libval"
  [ "$libval" = "on" ] && printf ' (a re-sign can still be killed at launch)'
  return 0
}

msoa_analyze() {
  local app="${1%/}"
  local plist exe bi dep macho fw fwmin tmpd host

  AN_APP="$app"
  AN_NAME=""
  AN_ID=""
  AN_VERSION=""
  AN_BUILD=""
  AN_MIN_OS=""
  AN_MIN_OS_SOURCE=""
  AN_MIN_BY_ARCH=0
  AN_EXE=""
  AN_EXE_MINOS=""
  AN_EXE_SDK=""
  AN_REQUIRED=""
  AN_ARCHS=""
  AN_ARCH_OK=1
  AN_ARCH_REASON=""
  AN_MACHO_COUNT=0
  AN_DEPS_MISSING=""
  AN_ADVISORY=""
  AN_ANALYZED=0
  AN_SIGNED=""
  AN_HARDENING=""
  AN_NEEDS_METAL=0

  if ! msoa_is_app_bundle "$app"; then
    AN_ARCH_OK=0
    AN_ARCH_REASON="not a macOS app bundle (Contents/Info.plist is missing)"
    return 1
  fi

  plist=$(msoa_app_plist "$app")
  AN_NAME=$(msoa_plist_get "$plist" CFBundleDisplayName)
  [ -n "$AN_NAME" ] || AN_NAME=$(msoa_plist_get "$plist" CFBundleName)
  [ -n "$AN_NAME" ] || AN_NAME=$(basename "$app" .app)
  AN_ID=$(msoa_plist_get "$plist" CFBundleIdentifier)
  AN_VERSION=$(msoa_plist_get "$plist" CFBundleShortVersionString)
  AN_BUILD=$(msoa_plist_get "$plist" CFBundleVersion)
  AN_MIN_OS=$(msoa_plist_get "$plist" LSMinimumSystemVersion)
  if [ -n "$AN_MIN_OS" ]; then
    AN_MIN_OS_SOURCE="Info.plist"
  fi
  if msoa_plist_get "$plist" LSMinimumSystemVersionByArchitecture >/dev/null 2>&1; then
    AN_MIN_BY_ARCH=1
  fi
  AN_ANALYZED=1
  msoa_hw_load

  exe=$(msoa_plist_get "$plist" CFBundleExecutable)
  if [ -n "$exe" ]; then
    AN_EXE="$app/Contents/MacOS/$exe"
  fi

  if [ -n "$AN_EXE" ] && [ -f "$AN_EXE" ]; then
    AN_ARCHS=$(msoa_macho_archs "$AN_EXE")
    bi=$(msoa_macho_build_info "$AN_EXE")
    if [ -n "$bi" ]; then
      AN_EXE_MINOS="${bi%%|*}"
      case "$bi" in
        *"|"*) AN_EXE_SDK="${bi##*|}" ;;
        *) AN_EXE_SDK="" ;;
      esac
    fi
    if msoa_macho_supports_arch "$AN_EXE" "$(msoa_host_arch)"; then
      AN_ARCH_OK=1
    elif [ "$(msoa_host_arch)" = "arm64" ] &&
      msoa_macho_supports_arch "$AN_EXE" "x86_64" &&
      msoa_rosetta_available; then
      AN_ARCH_OK=1
      AN_ARCH_REASON="x86_64-only binary, runs under Rosetta 2"
    else
      AN_ARCH_OK=0
      AN_ARCH_REASON="no $(msoa_host_arch) slice in the main executable (has: ${AN_ARCHS:-unknown})"
    fi
  elif [ -n "$exe" ]; then
    AN_ARCH_OK=0
    AN_ARCH_REASON="main executable not found: $AN_EXE"
  fi

  if msoa_have otool; then
    tmpd=$(msoa_tmpdir)
    msoa_macho_list "$app" >"$tmpd/machos"
    AN_MACHO_COUNT=$(wc -l <"$tmpd/machos" | tr -d ' ')
    case "$AN_MACHO_COUNT" in '' | *[!0-9]*) AN_MACHO_COUNT=0 ;; esac
    while IFS= read -r macho; do
      while IFS= read -r dep; do
        [ -n "$dep" ] || continue
        case "$dep" in
          */Metal.framework/* | */MetalKit.framework/* | */MetalPerformanceShaders.framework/*)
            AN_NEEDS_METAL=1
            ;;
        esac
        if fw=$(msoa_dep_framework_name "$dep"); then
          if [ -d "/System/Library/Frameworks/$fw.framework" ] ||
            [ -d "/System/Library/PrivateFrameworks/$fw.framework" ]; then
            continue
          fi
          fwmin=$(msoa_framework_min "$fw" 2>/dev/null)
          AN_ADVISORY="${AN_ADVISORY}${fw} (macOS >= ${fwmin:-?}) is not installed here
"
          continue
        fi
        msoa_is_system_dep "$dep" && continue
        msoa_resolve_dep "$macho" "$app" "$dep" >/dev/null && continue
        AN_DEPS_MISSING="${AN_DEPS_MISSING}${dep}  <-  ${macho#"$app"/}
"
      done < <(msoa_macho_deps "$macho")
    done <"$tmpd/machos"
  fi

  # Two gates, both real: LaunchServices checks LSMinimumSystemVersion, and
  # dyld refuses an image whose minos is newer than the running OS.
  AN_REQUIRED="$AN_MIN_OS"
  if [ -n "$AN_EXE_MINOS" ]; then
    if [ -n "$AN_REQUIRED" ]; then
      AN_REQUIRED=$(msoa_version_max "$AN_REQUIRED" "$AN_EXE_MINOS")
    else
      AN_REQUIRED="$AN_EXE_MINOS"
    fi
  fi

  if msoa_have codesign; then
    if codesign -v "$app" >/dev/null 2>&1; then
      AN_SIGNED="valid"
    else
      AN_SIGNED="ad-hoc, modified or unsigned"
    fi
    AN_HARDENING=$(msoa_hardening_line "$app")
    case "$AN_HARDENING" in
      *'library validation: on'*)
        AN_ADVISORY="${AN_ADVISORY}this app validates libraries: an ad-hoc signature has no team, so a translated copy can be killed at launch\n"
        ;;
    esac
  fi

  if [ "$AN_NEEDS_METAL" = "1" ] && [ -n "$HW_METAL" ] && [ "$HW_METAL" != "Supported" ]; then
    AN_ADVISORY="${AN_ADVISORY}the app links Metal, this Mac reports Metal: $HW_METAL
"
  fi
  case "$AN_ARCHS" in
    *x86_64h*)
      if [ "$(msoa_host_arch)" = "x86_64" ] && [ "$HW_AVX2" = "0" ]; then
        AN_ADVISORY="${AN_ADVISORY}the x86_64h slice needs AVX2, which this CPU does not report
"
      fi
      ;;
  esac
  return 0
}

msoa_verdict() {
  local host
  host=$(msoa_os_version)
  if [ "$AN_ANALYZED" != "1" ]; then
    printf 'unreadable\n'
    return 0
  fi
  if [ "$AN_ARCH_OK" != "1" ]; then
    printf 'incompatible-architecture\n'
    return 0
  fi
  if [ -n "$AN_REQUIRED" ] && ! msoa_version_ge "$host" "$AN_REQUIRED"; then
    printf 'needs-translation\n'
    return 0
  fi
  if [ -n "$AN_DEPS_MISSING" ]; then
    printf 'missing-dependencies\n'
    return 0
  fi
  printf 'ready\n'
}

# Called with an argument from 50-translate.sh (brief mode); shellcheck reads this file alone.
# shellcheck disable=SC2120
msoa_print_analysis() { # [brief]
  local brief="${1:-0}" verdict _fw_csv
  verdict=$(msoa_verdict)

  if [ "$brief" != "1" ]; then
    msoa_field "host" "$(msoa_describe_host)"
    msoa_field "machine" "${HW_MODEL:-unknown} (${HW_CHIP:-unknown}, $HW_CORES cores, $HW_RAM_GB GB)"
    msoa_field "app" "$AN_APP"
  fi
  msoa_field "name" "$AN_NAME"
  [ -n "$AN_ID" ] && msoa_field "bundle id" "$AN_ID"
  if [ -n "$AN_VERSION" ]; then
    msoa_field "version" "$AN_VERSION${AN_BUILD:+ (build $AN_BUILD)}"
  fi
  if [ -n "$AN_REQUIRED" ]; then
    if [ "$AN_REQUIRED" = "$AN_MIN_OS" ]; then
      msoa_field "requires" "macOS $AN_REQUIRED (Info.plist gate)"
    else
      msoa_field "requires" "macOS $AN_REQUIRED (Mach-O minos)"
    fi
  else
    msoa_field "requires" "unknown"
  fi
  if [ -n "$AN_EXE_MINOS" ]; then
    msoa_field "built for" "macOS $AN_EXE_MINOS${AN_EXE_SDK:+ (SDK $AN_EXE_SDK)}"
  fi
  msoa_field "architectures" "${AN_ARCHS:-unknown}"
  msoa_field "mach-o files" "$AN_MACHO_COUNT"
  [ -n "$AN_SIGNED" ] && msoa_field "signature" "$AN_SIGNED"
  [ -n "$AN_HARDENING" ] && msoa_field "hardened" "$AN_HARDENING"
  _fw_csv=$(msoa_frameworks_csv "$AN_APP")
  if [ -n "$_fw_csv" ]; then
    msoa_field "frameworks" "$_fw_csv"
  else
    msoa_field "frameworks" "-"
  fi
  msoa_field "verdict" "$verdict"

  if [ "$AN_ARCH_OK" != "1" ]; then
    msoa_say ""
    msoa_warn "$AN_ARCH_REASON"
  fi

  if [ -n "$AN_DEPS_MISSING" ]; then
    msoa_say ""
    msoa_say "  missing dependencies:"
    printf '%s' "$AN_DEPS_MISSING" | while IFS= read -r line; do
      [ -n "$line" ] || continue
      msoa_say "    - $line"
    done
  fi

  if [ -n "$AN_ADVISORY" ]; then
    msoa_say ""
    msoa_say "  compatibility notes:"
    printf '%s' "$AN_ADVISORY" | while IFS= read -r line; do
      [ -n "$line" ] || continue
      msoa_say "    - $line"
    done
  fi
}

msoa_scan_recommendation() {
  local verdict input="$1"
  verdict=$(msoa_verdict)
  case "$verdict" in
    ready)
      msoa_say "  No translation needed: open it normally."
      ;;
    needs-translation)
      msoa_say "  This app advertises macOS ${AN_REQUIRED}, this Mac has macOS $(msoa_os_version)."
      msoa_say "  Lift the launch gate with:  msoa translate \"$input\""
      if [ -n "$AN_DEPS_MISSING" ]; then
        msoa_say "  Translation also needs a framework pack for the libraries listed above."
      fi
      ;;
    missing-dependencies)
      msoa_say "  Third-party libraries are missing from the bundle."
      msoa_say "  Put them in ~/.msoa/frameworks (or pass --frameworks DIR), then run msoa translate."
      ;;
    incompatible-architecture)
      msoa_say "  The binary has no slice for $(msoa_host_arch); translation cannot fix that."
      ;;
    *)
      msoa_say "  The bundle could not be read; is it a complete .app?"
      ;;
  esac
}

msoa_cmd_scan() {
  local input=""
  while [ $# -gt 0 ]; do
    case "$1" in
      -*) msoa_die "unknown option: $1" ;;
      *)
        [ -z "$input" ] || msoa_die "scan takes one input at a time"
        input="$1"
        ;;
    esac
    shift
  done
  [ -n "$input" ] || msoa_die "usage: msoa scan <app|dmg|zip|pkg>"
  msoa_require_macos
  msoa_heading "MSoA scan"
  msoa_stage_input "$input" || exit 1
  msoa_analyze "$MSOAg_STAGE_APP"
  msoa_print_analysis
  msoa_say ""
  msoa_scan_recommendation "$input"
  # Before the app is launched: for a library this Mac lacks, say whether the
  # shim has a real implementation or can only answer NULL.
  msoa_shim_api_state "$MSOAg_STAGE_APP"
}

msoa_cmd_inspect() {
  local input="" app macho bi minos sdk archs
  while [ $# -gt 0 ]; do
    case "$1" in
      -*) msoa_die "unknown option: $1" ;;
      *)
        [ -z "$input" ] || msoa_die "inspect takes one input at a time"
        input="$1"
        ;;
    esac
    shift
  done
  [ -n "$input" ] || msoa_die "usage: msoa inspect <app|dmg|zip|pkg>"
  msoa_require_macos
  msoa_heading "MSoA inspect"
  msoa_stage_input "$input" || exit 1
  app="$MSOAg_STAGE_APP"
  msoa_analyze "$app"
  msoa_print_analysis

  if [ "$AN_MIN_BY_ARCH" = "1" ]; then
    msoa_note "Info.plist also has LSMinimumSystemVersionByArchitecture (translation removes it)"
  fi

  if msoa_have otool && [ "$AN_MACHO_COUNT" -gt 0 ]; then
    msoa_say ""
    msoa_say "  Mach-O payloads:"
    msoa_macho_list "$app" | head -n 40 | while IFS= read -r macho; do
      bi=$(msoa_macho_build_info "$macho")
      minos=""
      sdk=""
      if [ -n "$bi" ]; then
        minos="${bi%%|*}"
        case "$bi" in *"|"*) sdk="${bi##*|}" ;; esac
      fi
      archs=$(msoa_macho_archs "$macho")
      printf '    %-52s %-14s min %-7s sdk %s\n' \
        "${macho#"$app"/}" "${archs:-?}" "${minos:-?}" "${sdk:-?}"
    done
    msoa_say ""
    msoa_say "  Native dependencies outside the system:"
    msoa_macho_list "$app" | head -n 40 | while IFS= read -r macho; do
      msoa_macho_deps "$macho" | while IFS= read -r dep; do
        [ -n "$dep" ] || continue
        msoa_is_system_dep "$dep" && continue
        if msoa_resolve_dep "$macho" "$app" "$dep" >/dev/null; then
          printf '    %-52s %s\n' "$dep" "inside bundle"
        else
          printf '    %-52s %s\n' "$dep" "MISSING"
        fi
      done
    done
  fi

  # A bundle MSoA already shimmed says so here, so "why does this start?" has an
  # answer in the same report as everything else.
  msoa_shim_report "$app" || true
}
