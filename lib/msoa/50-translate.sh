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
  MSOAg_INPUT=""

  while [ $# -gt 0 ]; do
    case "$1" in
      --target)
        shift
        [ $# -gt 0 ] || msoa_die "--target needs a version (e.g. --target 10.15.7)"
        MSOAg_OPT_TARGET="$1"
        ;;
      --target=*) MSOAg_OPT_TARGET="${1#*=}" ;;
      --output | -o)
        shift
        [ $# -gt 0 ] || msoa_die "--output needs a directory"
        MSOAg_OPT_OUTPUT="$1"
        ;;
      --output=*) MSOAg_OPT_OUTPUT="${1#*=}" ;;
      --frameworks)
        shift
        [ $# -gt 0 ] || msoa_die "--frameworks needs a directory"
        MSOAg_OPT_FW="$1"
        ;;
      --frameworks=*) MSOAg_OPT_FW="${1#*=}" ;;
      --format)
        shift
        MSOAg_OPT_FORMAT="${1:-auto}"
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
        MSOAg_OPT_JOBS="$1"
        ;;
      --jobs=*) MSOAg_OPT_JOBS="${1#*=}" ;;
      --shim) MSOAg_OPT_SHIM=1 ;;
      --no-shim) MSOAg_OPT_SHIM=0 ;;
      --replace) MSOAg_OPT_REPLACE=1 ;;
      --keep-source)
        MSOAg_OPT_KEEP_SOURCE=1
        MSOAg_OPT_REPLACE=0
        ;;
      --force | -f) MSOAg_OPT_FORCE=1 ;;
      --dry-run | -n) MSOAg_OPT_DRY=1 ;;
      --no-sign) MSOAg_OPT_SIGN=0 ;;
      --keep-quarantine) MSOAg_OPT_KEEPQ=1 ;;
      --strict) MSOAg_OPT_STRICT=1 ;;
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
  local app="$1" target="$2" plist min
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
    if [ ! -f "$plist.msoa-orig" ]; then
      cp -p "$plist" "$plist.msoa-orig" 2>/dev/null || true
    fi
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
  MSOAg_MANIFEST="$app/Contents/.msoa-manifest"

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

msoa_sign_bundle() { # <app>
  local app="${1%/}" f item tmpd jobs log
  if ! msoa_have codesign; then
    msoa_warn "codesign is not available; the bundle is left unsigned"
    return 0
  fi
  tmpd=$(msoa_tmpdir)
  jobs="${MSOAg_JOBS:-$(msoa_hw_jobs)}"
  case "$jobs" in '' | *[!0-9]*) jobs=1 ;; esac

  msoa_macho_list "$app" | awk '{ print length, $0 }' | sort -rn | cut -d' ' -f2- >"$tmpd/items"
  if [ -s "$tmpd/items" ]; then
    if [ "$jobs" -gt 1 ] && msoa_have xargs; then
      log="$tmpd/failures"
      : >"$log"
      tr '\n' '\0' <"$tmpd/items" | MSOAg_SIGN_FAILS="$log" \
        xargs -0 -n 1 -P "$jobs" sh -c '
          codesign --force --sign - "$1" >/dev/null 2>&1 ||
            printf "%s\n" "$1" >>"$MSOAg_SIGN_FAILS"
        ' _
      if [ -s "$log" ]; then
        msoa_warn "$(grep -c . "$log") payload(s) could not be signed"
      fi
    else
      while IFS= read -r f; do
        [ -n "$f" ] || continue
        codesign --force --sign - "$f" >/dev/null 2>&1 ||
          msoa_warn "codesign failed: ${f#"$app"/}"
      done <"$tmpd/items"
    fi
  fi

  find "$app" -depth -type d \( -name '*.framework' -o -name '*.appex' -o -name '*.xpc' -o -name '*.bundle' \) 2>/dev/null >"$tmpd/bundles"
  while IFS= read -r item; do
    [ -n "$item" ] || continue
    codesign --force --sign - "$item" >/dev/null 2>&1 ||
      msoa_warn "codesign failed: ${item#"$app"/}"
  done <"$tmpd/bundles"

  codesign --force --deep --sign - "$app" >/dev/null 2>&1 ||
    msoa_warn "codesign failed for the outer bundle"
  return 0
}

msoa_verify_bundle() { # <app>
  local app="${1%/}" out
  if ! msoa_have codesign; then
    msoa_note "codesign is not available: skipping signature verification"
    return 0
  fi
  if out=$(codesign --verify --deep --strict "$app" 2>&1); then
    msoa_ok "the signature verifies"
    return 0
  fi
  msoa_warn "signature verification failed: ${out%%$'\n'*}"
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

  if [ -d "$abs_in" ]; then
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
  local dest_app final_out volname verdict can_replace=0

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
  [ -e "$dest_app" ] && rm -rf "$dest_app"
  ditto "$app" "$dest_app" || msoa_die "copy failed: ditto \"$app\" \"$dest_app\""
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
  : >"$dest_app/Contents/.msoa-manifest" 2>/dev/null || true
  msoa_patch_min_os "$dest_app" "$target"
  msoa_patch_binary_minos "$dest_app" "$target"
  if [ ! -s "$dest_app/Contents/.msoa-manifest" ]; then
    rm -f "$dest_app/Contents/.msoa-manifest" 2>/dev/null || true
  fi
  if [ "$MSOAg_PATCHED_PLISTS" -gt 0 ] || [ "$MSOAg_PATCHED_BINARIES" -gt 0 ]; then
    msoa_ok "lowered $MSOAg_PATCHED_PLISTS Info.plist gate(s) and $MSOAg_PATCHED_BINARIES Mach-O payload(s) to macOS $target"
  else
    msoa_ok "nothing to lower: this app already targets macOS $target or older"
  fi

  msoa_step "[5/8] repairing native dependencies"
  msoa_repair_deps "$dest_app"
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

  msoa_step "[6/8] re-signing"
  if [ "$MSOAg_OPT_SIGN" = "1" ]; then
    msoa_sign_bundle "$dest_app"
    msoa_ok "ad-hoc signature applied"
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
      if [ "$MSOAg_OPT_STRICT" = "1" ]; then
        msoa_report_end "failed: verification"
        msoa_die "strict mode: the translated bundle does not verify"
      fi
      msoa_note "the app may still launch; Gatekeeper will ask you to confirm once"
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
  if [ "$format" = "app" ]; then
    msoa_registry_record "$MSOAg_LAST_OUTPUT"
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
  local app="" plist orig restored=0 manifest kind rel old
  while [ $# -gt 0 ]; do
    case "$1" in
      -*) msoa_die "unknown option: $1" ;;
      *) app="$1" ;;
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

  manifest="$app/Contents/.msoa-manifest"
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

  if [ "$restored" -gt 0 ]; then
    msoa_sign_bundle "$app"
    msoa_ok "re-signed after restore"
  else
    msoa_note "no MSoA changes found in $app"
  fi
}
