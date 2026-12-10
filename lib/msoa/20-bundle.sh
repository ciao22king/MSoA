# shellcheck shell=bash
#
# MSoA — bundle, plist and Mach-O helpers.

# --- plists ---------------------------------------------------------------

msoa_plistbuddy() { printf '%s\n' "${MSOA_PLISTBUDDY:-/usr/libexec/PlistBuddy}"; }

msoa_plist_get() { # <plist> <key>
  local pb out rc
  pb=$(msoa_plistbuddy)
  out=$("$pb" -c "Print :$2" "$1" 2>/dev/null)
  rc=$?
  case "$out" in '(null)' | null) out="" ;; esac
  printf '%s\n' "$out"
  return $rc
}

msoa_plist_set() { # <plist> <key> <value>
  local pb
  pb=$(msoa_plistbuddy)
  if "$pb" -c "Print :$2" "$1" >/dev/null 2>&1; then
    "$pb" -c "Set :$2 $3" "$1" >/dev/null 2>&1
  else
    "$pb" -c "Add :$2 string $3" "$1" >/dev/null 2>&1
  fi
}

msoa_plist_delete() { # <plist> <key>
  local pb
  pb=$(msoa_plistbuddy)
  "$pb" -c "Delete :$2" "$1" >/dev/null 2>&1 || true
}

# --- bundles --------------------------------------------------------------

msoa_app_plist() { printf '%s\n' "${1%/}/Contents/Info.plist"; }

msoa_is_app_bundle() {
  [ -d "${1%/}" ] && [ -f "${1%/}/Contents/Info.plist" ]
}

# Every Info.plist inside the bundle (nested helpers, appex, frameworks).
msoa_bundle_plists() {
  find "${1%/}" -type f -name 'Info.plist' ! -name '*.msoa-orig' 2>/dev/null
}

msoa_bundle_label() { # <plist> — short label for humans
  local plist="$1" label
  label=$(basename "$(dirname "$plist")")
  printf '%s\n' "$label"
}

# --- Mach-O ---------------------------------------------------------------

msoa_is_macho() {
  [ -f "$1" ] || return 1
  file -b "$1" 2>/dev/null | grep -q 'Mach-O'
}

# Every Mach-O a re-sign must reach: executables, libraries, and the binaries
# bundles keep under Frameworks, XPCServices, PlugIns and Library, plus the
# Node and .dof add-ons that ship without the execute bit or a library name.
# msoa_macho_list still asks `file` about the batch, so the wider find stays
# cheap on a large bundle.
msoa_macho_candidates() {
  find "${1%/}" -type f \( -perm -u+x -o -name '*.dylib' -o -name '*.so' \
    -o -path '*/Contents/Frameworks/*' -o -path '*/Contents/XPCServices/*' \
    -o -path '*/Contents/PlugIns/*' -o -path '*/Contents/Library/*' \
    -o -name '*.node' -o -name '*.dof' \) \
    ! -name '*.msoa-orig' 2>/dev/null
}

msoa_macho_list() {
  local app="${1%/}" f
  # A large bundle has thousands of candidates. One `file` process per file is
  # the slowest part of a translation, so ask `file` about a batch at a time
  # (xargs keeps the order) and keep the per-file fallback for hosts without it.
  if [ -f "$app" ] || [ -d "$app" ]; then
    if msoa_have xargs && msoa_have file; then
      msoa_macho_candidates "$app" | tr '\n' '\0' |
        xargs -0 -n 128 file 2>/dev/null |
        sed -n 's/: *Mach-O.*$//p'
      return 0
    fi
  fi
  msoa_macho_candidates "$app" | while IFS= read -r f; do
    if msoa_is_macho "$f"; then
      printf '%s\n' "$f"
    fi
  done
}

# msoa_desktop_link <app> — a Desktop icon for an installed app.
#
# A symlink to the bundle is enough: Finder resolves it and keeps drawing the
# app's own icon, so the desktop item looks like the app itself and is named
# "<App> (MSoA).app" to mark it as the translated copy.
msoa_desktop_link() {
  local app desktop label link
  app=$(msoa_abspath "${1%/}")
  desktop="$HOME/Desktop"
  label=$(basename "$app" .app)
  if [ ! -d "$desktop" ]; then
    msoa_note "no Desktop folder: skipping the desktop icon"
    return 0
  fi
  link="$desktop/$label (MSoA).app"
  if [ -e "$link" ] && [ ! -L "$link" ]; then
    msoa_note "desktop icon kept as it is (something else is already there): $link"
    return 0
  fi
  rm -rf "$link" 2>/dev/null || true
  if ln -s "$app" "$link" 2>/dev/null; then
    msoa_ok "desktop icon: $link"
    return 0
  fi
  msoa_warn "could not create the desktop icon: $link"
  return 0
}

msoa_macho_archs() { # <file>
  local f="$1" out
  if msoa_have lipo; then
    out=$(lipo -archs "$f" 2>/dev/null)
    if [ -n "$out" ]; then
      printf '%s\n' "$out"
      return 0
    fi
  fi
  file -b "$f" 2>/dev/null |
    sed -n 's/.*Mach-O.*\(x86_64h\|x86_64\|arm64e\|arm64\|i386\|ppc\).*/\1/p'
}

msoa_macho_supports_arch() { # <file> <arch>
  local archs
  archs=$(msoa_macho_archs "$1")
  case " $archs " in
    *" $2 "*) return 0 ;;
  esac
  case "$archs" in
    *"$2"*) return 0 ;;
  esac
  return 1
}

# Prints "minos|sdk" for the first load command found (empty when unknown).
msoa_macho_build_info() {
  msoa_have otool || return 0
  otool -l "$1" 2>/dev/null | awk '
    /LC_BUILD_VERSION/ { mode = "bv"; next }
    /LC_VERSION_MIN_MACOSX/ { mode = "vm"; next }
    mode == "bv" && $1 == "minos" { minos = $2 }
    mode == "bv" && $1 == "sdk" { sdk = $2 }
    mode == "vm" && $1 == "version" { minos = $2 }
    mode == "vm" && $1 == "sdk" { sdk = $2 }
    END { if (minos != "") printf "%s|%s\n", minos, sdk }
  ' | head -n 1
}

msoa_macho_deps() {
  msoa_have otool || return 0
  otool -L "$1" 2>/dev/null | awk 'NR > 1 { print $1 }' | sed 's/:$//'
}

msoa_macho_rpaths() {
  msoa_have otool || return 0
  otool -l "$1" 2>/dev/null | awk '
    $1 == "cmd" && $2 == "LC_RPATH" { want = 1; next }
    want == 1 && $1 == "path" { print $2; want = 0 }
  '
}

# --- dependency resolution ------------------------------------------------

msoa_is_system_dep() {
  case "$1" in
    /usr/lib/* | /usr/libexec/* | /System/* | /Library/Apple/*) return 0 ;;
  esac
  return 1
}

# msoa_resolve_dep <macho> <app> <dep> — prints the existing path, or nothing.
msoa_resolve_dep() {
  local macho="$1" dep="$3" dir p rp
  dir=$(dirname "$macho")
  case "$dep" in
    @executable_path/*) p="$dir/${dep#@executable_path/}" ;;
    @loader_path/*) p="$dir/${dep#@loader_path/}" ;;
    @rpath/*)
      while IFS= read -r rp; do
        case "$rp" in
          @executable_path/*) p="$dir/${rp#@executable_path/}/${dep#@rpath/}" ;;
          @loader_path/*) p="$dir/${rp#@loader_path/}/${dep#@rpath/}" ;;
          /*) p="$rp/${dep#@rpath/}" ;;
          *) p="" ;;
        esac
        if [ -n "$p" ] && [ -e "$p" ]; then
          printf '%s\n' "$p"
          return 0
        fi
      done < <(msoa_macho_rpaths "$macho")
      return 1
      ;;
    /*) p="$dep" ;;
    *) return 1 ;;
  esac
  if [ -e "$p" ]; then
    printf '%s\n' "$p"
    return 0
  fi
  return 1
}

# msoa_find_framework <dep> — look for a replacement in the framework packs.
msoa_find_framework() {
  local dep="$1" base name dir cand dirs
  base=$(basename "$dep")
  name=""
  case "$dep" in
    *.framework/*) name=$(printf '%s' "$dep" | sed 's#.*/\([^/]*\.framework\)/.*#\1#') ;;
    *.framework) name=$(basename "$dep") ;;
  esac
  dirs=$(printf '%s' "$MSOAg_FW_DIRS" | tr ':' '\n')
  while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    # shellcheck disable=SC2088 # the literal ~/ prefix is matched on purpose, then expanded by hand
    case "$dir" in
      "~/"*) dir="$HOME/${dir#\~/}" ;;
      "~") dir="$HOME" ;;
    esac
    [ -d "$dir" ] || continue
    if [ -n "$name" ]; then
      cand=$(find "$dir" -maxdepth 5 -type d -name "$name" 2>/dev/null | head -n 1)
      if [ -n "$cand" ]; then
        printf '%s\n' "$cand"
        return 0
      fi
    fi
    cand=$(find "$dir" -maxdepth 5 -type f -name "$base" 2>/dev/null | head -n 1)
    if [ -n "$cand" ]; then
      printf '%s\n' "$cand"
      return 0
    fi
  done <<EOF
$dirs
EOF
  return 1
}

# Framework name of a /System/Library/... dependency, empty otherwise.
msoa_dep_framework_name() {
  local dep="$1" rest
  case "$dep" in
    /System/Library/Frameworks/*) rest="${dep#/System/Library/Frameworks/}" ;;
    /System/Library/PrivateFrameworks/*) rest="${dep#/System/Library/PrivateFrameworks/}" ;;
    *) return 1 ;;
  esac
  case "$rest" in
    *.framework/*) printf '%s\n' "${rest%%.framework/*}" ;;
    *) return 1 ;;
  esac
}

# The table `msoa sysupdate` refreshes wins over the one shipped with MSoA.
msoa_framework_table() {
  if [ -r "$MSOAg_STATE_DIR/frameworks.tsv" ]; then
    printf '%s\n' "$MSOAg_STATE_DIR/frameworks.tsv"
    return 0
  fi
  printf '%s\n' "$MSOAg_DATA/frameworks.tsv"
}

msoa_framework_min() { # <FrameworkName> — advisory minimum macOS from the table
  local table fw minv note
  table=$(msoa_framework_table)
  [ -r "$table" ] || return 0
  while IFS='	' read -r fw minv note; do
    case "$fw" in '' | '#'*) continue ;; esac
    if [ "$fw" = "$1" ]; then
      printf '%s\n' "$minv"
      return 0
    fi
  done <"$table"
  return 0
}
