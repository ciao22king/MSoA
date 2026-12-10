# shellcheck shell=bash
#
# MSoA — input staging: .app, .dmg, .zip and .pkg.

msoa_dmg_attach() { # <dmg> <mountpoint>
  local dmg="$1" mp="$2" out
  if ! msoa_have hdiutil; then
    msoa_err "hdiutil is required to open .dmg files"
    return 1
  fi
  mkdir -p "$mp" || return 1
  out=$(hdiutil attach -readonly -nobrowse -noautoopen -noverify -mountpoint "$mp" "$dmg" 2>&1)
  if [ $? -ne 0 ]; then
    msoa_err "hdiutil could not mount $(basename "$dmg")"
    printf '%s\n' "$out" | sed 's/^/  /' >&2
    return 1
  fi
  MSOAg_MOUNTED="$mp"
  msoa_log "mounted $dmg at $mp"
  return 0
}

# msoa_dmg_create <app> <out.dmg> <volume-name>
# Rebuilds a disk image for the translated bundle, with the usual
# drag-to-Applications symlink so the result behaves like the original installer.
msoa_dmg_create() {
  local app="${1%/}" out="$2" vol="$3" stage name dmg_format created
  if ! msoa_have hdiutil; then
    msoa_err "hdiutil is required to build a .dmg"
    return 1
  fi
  msoa_have ditto || {
    msoa_err "ditto is required to stage the .dmg"
    return 1
  }

  stage=$(msoa_tmpdir)
  mkdir -p "$stage/root" || return 1
  name=$(basename "$app")
  ditto "$app" "$stage/root/$name" || {
    msoa_err "could not stage the app for packaging"
    return 1
  }
  [ -e "$stage/root/Applications" ] || ln -s /Applications "$stage/root/Applications" 2>/dev/null || true

  vol=$(printf '%s' "$vol" | tr -d ':' | cut -c1-27)
  [ -n "$vol" ] || vol="MSoA"
  rm -f "$out" 2>/dev/null || true
  mkdir -p "$(dirname "$out")" 2>/dev/null || true

  # LZFSE first: it builds and mounts faster than zlib on every Mac that has
  # it, and falls back to plain zlib for older hdiutil builds.
  created=0
  for dmg_format in ULFO UDZO; do
    rm -f "$out" 2>/dev/null || true
    if hdiutil create -quiet -volname "$vol" -srcfolder "$stage/root" -fs HFS+ \
      -ov -format "$dmg_format" "$out" >/dev/null 2>&1; then
      created=1
      break
    fi
  done
  if [ "$created" != "1" ]; then
    msoa_err "hdiutil could not create $out"
    return 1
  fi
  if ! hdiutil verify "$out" >/dev/null 2>&1; then
    msoa_warn "the new disk image does not verify: $out"
  fi
  msoa_ok "created $(basename "$out")"
  return 0
}

msoa_dmg_detach() {
  [ -n "$MSOAg_MOUNTED" ] || return 0
  hdiutil detach "$MSOAg_MOUNTED" -force >/dev/null 2>&1 || true
  msoa_log "detached $MSOAg_MOUNTED"
  MSOAg_MOUNTED=""
}

# msoa_stage_pkg_scripts <final-output> — keep a .pkg's install scripts.
#
# Translation of a .pkg produces an .app (or a .dmg holding it), not a package,
# so its scripts would otherwise vanish. They are copied beside the output as
# <name>-pkg-scripts/, modes intact, and listed. Running them stays the user's
# call: they expect the package's own install context.
msoa_stage_pkg_scripts() {
  local final="${1%/}" dir name dest files
  [ -n "${MSOAg_STAGE_SCRIPTS:-}" ] || return 0
  [ -d "$MSOAg_STAGE_SCRIPTS" ] || return 0
  dir=$(dirname "$final")
  name=$(basename "$final")
  case "$name" in
    *.dmg) name="${name%.dmg}" ;;
    *.app) name="${name%.app}" ;;
  esac
  dest="$dir/$name-pkg-scripts"
  rm -rf "$dest"
  mkdir -p "$dest" || return 1
  cp -R "$MSOAg_STAGE_SCRIPTS/." "$dest/" 2>/dev/null || return 1
  files=$(cd "$dest" && ls -1 2>/dev/null | tr '\n' ' ')
  msoa_note "kept the package's install scripts in $dest: $files"
  msoa_note "they were not run and not rewritten: check them before using them"
  return 0
}

# Shallowest .app under a directory: that is the one a user would drag out.
msoa_find_app_dir() {
  local root="${1%/}" best
  best=$(find "$root" -maxdepth 5 -type d -name '*.app' 2>/dev/null |
    awk -F/ '{ print NF "\t" $0 }' | sort -n -k1,1 | cut -f2- | head -n 1)
  [ -n "$best" ] || return 1
  printf '%s\n' "$best"
}

# msoa_stage_input <path>
# Sets MSOAg_STAGE_APP (path to a readable .app) and MSOAg_STAGE_DIR.
msoa_stage_input() {
  local input="$1" tmp app
  MSOAg_STAGE_DIR=""
  MSOAg_STAGE_APP=""

  if [ ! -e "$input" ]; then
    msoa_err "no such file or directory: $input"
    return 1
  fi

  if msoa_is_app_bundle "$input"; then
    MSOAg_STAGE_APP=$(msoa_abspath "$input")
    return 0
  fi

  case "$input" in
    *.dmg | *.DMG)
      tmp=$(msoa_tmpdir)
      MSOAg_STAGE_DIR="$tmp"
      msoa_note "mounting $(basename "$input")"
      msoa_dmg_attach "$input" "$tmp/mnt" || return 1
      if ! app=$(msoa_find_app_dir "$tmp/mnt"); then
        msoa_err "no .app bundle found inside $(basename "$input")"
        msoa_dmg_detach
        return 1
      fi
      MSOAg_STAGE_APP="$app"
      ;;
    *.zip | *.ZIP)
      tmp=$(msoa_tmpdir)
      MSOAg_STAGE_DIR="$tmp"
      msoa_have ditto || {
        msoa_err "ditto is required to open .zip archives"
        return 1
      }
      msoa_note "expanding $(basename "$input")"
      ditto -x -k "$input" "$tmp/zip" || {
        msoa_err "could not expand $(basename "$input")"
        return 1
      }
      if ! app=$(msoa_find_app_dir "$tmp/zip"); then
        msoa_err "no .app bundle found inside $(basename "$input")"
        return 1
      fi
      MSOAg_STAGE_APP="$app"
      ;;
    *.pkg | *.PKG)
      tmp=$(msoa_tmpdir)
      MSOAg_STAGE_DIR="$tmp"
      msoa_have pkgutil || {
        msoa_err "pkgutil is required to expand .pkg installers"
        return 1
      }
      msoa_note "expanding $(basename "$input")"
      pkgutil --expand-full "$input" "$tmp/pkg" >/dev/null 2>&1 || {
        msoa_err "could not expand $(basename "$input")"
        return 1
      }
      if ! app=$(msoa_find_app_dir "$tmp/pkg"); then
        msoa_err "no .app bundle found inside $(basename "$input")"
        return 1
      fi
      MSOAg_STAGE_APP="$app"
      # A package may carry pre/post-install scripts. They are never run and
      # never rewritten here: the translated app lands where the package said,
      # so their paths still name the right place. They are set aside and
      # copied next to the output at the end, so translation cannot lose them.
      MSOAg_STAGE_SCRIPTS=$(find "$tmp/pkg" -type d -name Scripts 2>/dev/null | head -n 1)
      ;;
    *)
      msoa_err "unsupported input: $input (expected .app, .dmg, .zip or .pkg)"
      return 1
      ;;
  esac
  return 0
}
