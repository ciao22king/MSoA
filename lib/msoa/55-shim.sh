# shellcheck shell=bash
#
# MSoA — compatibility shim ("make the app use the APIs this macOS has").
#
# When an app links a system library your macOS never shipped, dyld stops before
# main(): "Library not loaded: /System/Library/Frameworks/Charts.framework/…".
# Lowering minos does not help, because the library really is not there.
#
# The shim builds a stand-in dylib that carries the missing library's role:
# same install name, stubs for the symbols the app asks for (they return NULL),
# the load commands rewritten to point at it, and a fresh ad-hoc signature. The
# app then starts: every code path that does not touch the missing API works,
# the ones that do get a null result instead of a launch failure.
#
# This is blunt on purpose and strictly opt-in (--shim / msoa shim): a stub
# cannot recreate Apple's implementation, so an app whose main feature needs the
# missing API will start and then misbehave. MSoA prints every library and every
# symbol it stubbed, so the result is never a mystery.

MSOAg_OPT_SHIM=0
MSOAg_SHIM_LIBS=""
MSOAg_SHIM_SYMBOLS=""
MSOAg_SHIM_BUILT=0
MSOAg_SHIM_PATCHED=0

# Symbols that belong to the Objective-C/Swift runtime every macOS has: stubbing
# them would break the app rather than help it.
msoa_shim_protected_symbol() {
  case "$1" in
    _OBJC_CLASS_\$_NS*) return 0 ;;
    _OBJC_METACLASS_\$_NS*) return 0 ;;
    _objc_*) return 0 ;;
    _swift_*) return 0 ;;
    _\$sSo*) return 0 ;;
    _\$sSS* | _\$sSb* | _\$sSd* | _\$sSf* | _\$sSi* | _\$sSu*) return 0 ;;
  esac
  return 1
}

# Symbols a Mach-O defines (exported).
msoa_shim_defined() { # <file>
  nm -gU "$1" 2>/dev/null | awk 'NF >= 2 { print $NF }'
}

# Symbols a Mach-O does not resolve itself.
msoa_shim_undefined() { # <macho>
  nm -gu "$1" 2>/dev/null | awk 'NF >= 2 { print $NF }' | sort -u
}

# msoa_shim_plan <app>
# 0 = there is something to stub, 2 = nothing missing, 1 = cannot analyse.
msoa_shim_plan() {
  local app="${1%/}" tmp macho dep defined undef
  MSOAg_SHIM_LIBS=""
  MSOAg_SHIM_SYMBOLS=""

  if ! msoa_have otool || ! msoa_have nm; then
    msoa_warn "otool and nm are required for the shim (run: xcode-select --install)"
    return 1
  fi

  tmp=$(msoa_tmpdir)
  msoa_macho_list "$app" >"$tmp/machos"
  if [ ! -s "$tmp/machos" ]; then
    msoa_warn "no Mach-O payloads found in $app"
    return 1
  fi

  # 1. Libraries this Mac does not have. Everything under /usr/lib lives in the
  # dyld shared cache and is always present; @rpath/@loader_path is in-bundle.
  while IFS= read -r macho; do
    msoa_macho_deps "$macho" >>"$tmp/deps"
  done <"$tmp/machos"
  sort -u "$tmp/deps" >"$tmp/deps.uniq"
  : >"$tmp/missing"
  while IFS= read -r dep; do
    [ -n "$dep" ] || continue
    case "$dep" in
      @*) continue ;;
      /usr/lib/* | /usr/libexec/*) continue ;;
    esac
    [ -e "$dep" ] && continue
    printf '%s\n' "$dep" >>"$tmp/missing"
  done <"$tmp/deps.uniq"

  if [ ! -s "$tmp/missing" ]; then
    return 2
  fi

  # 2. Undefined symbols that nothing the app links can provide.
  defined="$tmp/defined"
  undef="$tmp/undef"
  : >"$defined"
  while IFS= read -r macho; do
    msoa_shim_defined "$macho" >>"$defined"
  done <"$tmp/machos"
  while IFS= read -r dep; do
    [ -e "$dep" ] || continue
    msoa_shim_defined "$dep" >>"$defined"
  done <"$tmp/deps.uniq"
  sort -u "$defined" -o "$defined"

  : >"$undef"
  while IFS= read -r macho; do
    msoa_shim_undefined "$macho" >>"$undef"
  done <"$tmp/machos"
  sort -u "$undef" -o "$undef"

    comm -23 "$undef" "$defined" >"$tmp/unresolved" 2>/dev/null || cp "$undef" "$tmp/unresolved"
  : >"$tmp/symbols"
  while IFS= read -r sym; do
    [ -n "$sym" ] || continue
    msoa_shim_protected_symbol "$sym" && continue
    printf '%s\n' "$sym" >>"$tmp/symbols"
  done <"$tmp/unresolved"

  MSOAg_SHIM_LIBS=$(cat "$tmp/missing")
  MSOAg_SHIM_SYMBOLS=$(cat "$tmp/symbols")
  MSOAg_SHIM_PLAN_DIR="$tmp"
  if [ -z "$MSOAg_SHIM_SYMBOLS" ]; then
    msoa_warn "the missing libraries provide no symbol this app references: nothing to stub"
    return 1
  fi
  return 0
}

# msoa_shim_write_c <out.c> <library> [symbols...]
# The generated stub: one exported function per missing symbol returning NULL,
# and an empty Objective-C root class for every OBJC_CLASS symbol asked for.
msoa_shim_write_c() {
  local out="$1" lib="$2" sym ident n=0 classes=""
  shift 2
  {
    printf '/* MSoA compatibility shim — generated, not Apple code.\n'
    printf ' * stand-in for: %s\n' "$lib"
    printf ' * Every symbol below is a stub: it returns NULL and does nothing.\n */\n\n'
  } >"$out" || return 1

  for sym in "$@"; do
    [ -n "$sym" ] || continue
    case "$sym" in
      _OBJC_CLASS_\$_*)
        ident="${sym#_OBJC_CLASS_\$_}"
        classes="$classes $ident"
        {
          printf '__attribute__((objc_root_class)) @interface %s\n@end\n' "$ident"
          printf '@implementation %s\n@end\n\n' "$ident"
        } >>"$out"
        ;;
      *)
        n=$((n + 1))
        {
          printf '__attribute__((visibility("default"))) void *msoa_stub_%d(void) __asm__("%s");\n' "$n" "$sym"
          printf 'void *msoa_stub_%d(void) { return 0; }\n\n' "$n"
        } >>"$out"
        ;;
    esac
  done
  return 0
}

# msoa_shim_apply <app> [target] [dry-run]
msoa_shim_apply() {
  local app="${1%/}" target="${2:-}" dry="${3:-0}"
  local lib name shimname fw src macho n=0 total_libs=0 sym_count=0
  local arch minver

  MSOAg_SHIM_BUILT=0
  MSOAg_SHIM_PATCHED=0
  MSOAg_SHIM_PLAN_DIR=""

  msoa_shim_plan "$app"
  case "$?" in
    0) ;;
    2)
      msoa_ok "every system library this app links exists on this macOS"
      return 0
      ;;
    *) return 1 ;;
  esac

  total_libs=$(printf '%s' "$MSOAg_SHIM_LIBS" | grep -c .)
  sym_count=$(printf '%s' "$MSOAg_SHIM_SYMBOLS" | grep -c .)
  arch="${MSOA_ARCH:-$(msoa_host_arch)}"
  minver=$(msoa_normalize_version "${target:-$(msoa_os_version)}")
  [ -n "$minver" ] || minver=$(msoa_os_version)

  msoa_field "shim libraries" "$total_libs"
  msoa_field "shim symbols" "$sym_count"
  while IFS= read -r lib; do
    [ -n "$lib" ] || continue
    msoa_note "missing: $lib"
  done <<EOF
$MSOAg_SHIM_LIBS
EOF

  if [ "$dry" = "1" ]; then
    msoa_note "dry run: nothing was built"
    msoa_note "would write a stub dylib per missing library into Contents/Frameworks,"
    msoa_note "rebind those load commands to @rpath and re-sign the bundle"
    return 0
  fi
  if ! msoa_have clang; then
    msoa_warn "clang is required to build the shim (run: xcode-select --install)"
    return 1
  fi

  fw="$app/Contents/Frameworks"
  mkdir -p "$fw" || {
    msoa_warn "cannot create $fw"
    return 1
  }

  while IFS= read -r lib; do
    [ -n "$lib" ] || continue
    name=$(basename "$lib")
    name=$(printf '%s' "$name" | tr -c 'A-Za-z0-9._-' '-')
    shimname="libmsoa-shim-$name.dylib"
    src="$MSOAg_SHIM_PLAN_DIR/$shimname.c"

    # shellcheck disable=SC2086
    msoa_shim_write_c "$src" "$lib" $MSOAg_SHIM_SYMBOLS || {
      msoa_warn "could not write the stub source for $name"
      continue
    }
    if ! clang -w -dynamiclib -arch "$arch" -mmacosx-version-min="$minver" \
      -Wl,-install_name,"@rpath/$shimname" -o "$fw/$shimname" "$src" -lobjc 2>"$src.log"; then
      msoa_warn "clang could not build the stub for $name: $(head -n 1 "$src.log" 2>/dev/null)"
      continue
    fi
    MSOAg_SHIM_BUILT=$((MSOAg_SHIM_BUILT + 1))
    msoa_ok "built $shimname ($sym_count stub symbol(s))"

    while IFS= read -r macho; do
      [ -n "$macho" ] || continue
      msoa_macho_deps "$macho" | grep -Fxq "$lib" || continue
      if install_name_tool -change "$lib" "@rpath/$shimname" "$macho" 2>/dev/null; then
        n=$((n + 1))
      else
        msoa_warn "could not rebind $name in ${macho#$app/}"
      fi
    done <"$MSOAg_SHIM_PLAN_DIR/machos"

    if msoa_have install_name_tool; then
      while IFS= read -r macho; do
        [ -n "$macho" ] || continue
        install_name_tool -add_rpath "@executable_path/../Frameworks" "$macho" >/dev/null 2>&1 || true
      done <"$MSOAg_SHIM_PLAN_DIR/machos"
    fi
    if msoa_have codesign; then
      codesign --force --sign - "$fw/$shimname" >/dev/null 2>&1 || true
    fi
  done <<EOF
$MSOAg_SHIM_LIBS
EOF

  MSOAg_SHIM_PATCHED=$n
  {
    printf '# generated by msoa: stub libraries and symbols\n'
    printf '%s\n' "$MSOAg_SHIM_LIBS" | while IFS= read -r lib; do
      [ -n "$lib" ] && printf 'library\t%s\n' "$lib"
    done
    printf '%s\n' "$MSOAg_SHIM_SYMBOLS" | while IFS= read -r sym; do
      [ -n "$sym" ] && printf 'symbol\t%s\n' "$sym"
    done
  } >"$app/Contents/.msoa-shim" 2>/dev/null || true

  msoa_ok "$MSOAg_SHIM_BUILT stub library(ies), $n load command(s) rebound"
  msoa_warn "stubs return NULL: the app now starts, but whatever uses those APIs will not work"
  return 0
}

msoa_cmd_shim() {
  local app="" dry=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run | -n) dry=1 ;;
      -*) msoa_die "unknown option: $1 (see: msoa help shim)" ;;
      *)
        [ -z "$app" ] || msoa_die "shim takes one app"
        app="$1"
        ;;
    esac
    shift
  done
  [ -n "$app" ] || msoa_die "usage: msoa shim <app> [--dry-run]"
  msoa_require_macos
  msoa_is_app_bundle "$app" || msoa_die "not an app bundle: $app"
  app=$(msoa_abspath "${app%/}")

  msoa_heading "MSoA shim"
  msoa_field "app" "$app"
  msoa_field "host" "$(msoa_describe_host)"
  msoa_shim_apply "$app" "" "$dry" || exit 1
  if [ "$dry" = "1" ] || [ "$MSOAg_SHIM_BUILT" = "0" ]; then
    return 0
  fi
  msoa_step "re-signing the shimmed bundle"
  msoa_sign_bundle "$app"
  msoa_verify_bundle "$app" || true
  msoa_heading "Result"
  msoa_field "stub libraries" "$MSOAg_SHIM_BUILT"
  msoa_field "rebound" "$MSOAg_SHIM_PATCHED"
  msoa_say ""
  msoa_say "  Launch it and try the feature you need. If it is the feature that"
  msoa_say "  needs the missing API, it will be empty or crash there — the rest runs."
  msoa_say "  Undo with:  msoa revert-shim \"$app\""
}

# Put back the original load commands and drop the stubs.
msoa_cmd_revert_shim() {
  local app="" manifest lib shim macho n=0
  while [ $# -gt 0 ]; do
    case "$1" in
      -*) msoa_die "unknown option: $1" ;;
      *) app="$1" ;;
    esac
    shift
  done
  [ -n "$app" ] || msoa_die "usage: msoa revert-shim <app>"
  msoa_is_app_bundle "$app" || msoa_die "not an app bundle: $app"
  app=$(msoa_abspath "${app%/}")
  manifest="$app/Contents/.msoa-shim"
  [ -f "$manifest" ] || msoa_die "no shim recorded in $app"

  while IFS=$'\t' read -r kind value || [ -n "$kind" ]; do
    [ "$kind" = "library" ] || continue
    [ -n "$value" ] || continue
    lib="$value"
    shim="libmsoa-shim-$(printf '%s' "$(basename "$lib")" | tr -c 'A-Za-z0-9._-' '-').dylib"
    while IFS= read -r macho; do
      [ -n "$macho" ] || continue
      msoa_macho_deps "$macho" | grep -Fxq "@rpath/$shim" || continue
      if install_name_tool -change "@rpath/$shim" "$lib" "$macho" 2>/dev/null; then
        n=$((n + 1))
      else
        msoa_warn "could not restore $lib in ${macho#$app/}"
      fi
    done < <(msoa_macho_list "$app")
    rm -f "$app/Contents/Frameworks/$shim" 2>/dev/null || true
  done <"$manifest"
  rm -f "$manifest" 2>/dev/null || true

  msoa_ok "$n load command(s) restored"
  if [ "$n" -gt 0 ]; then
    msoa_sign_bundle "$app"
    msoa_ok "re-signed after removing the shim"
  fi
}
