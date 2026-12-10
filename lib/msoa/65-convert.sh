# shellcheck shell=bash
#
# MSoA convert — transport wrappers between archive formats, on any host.
#
# convert never patches a gate and never re-signs: it only carries the bytes
# from one container to another, so an artifact built on one OS opens on the
# other. The payload always travels as a zip:
#
#   dir/.app ──┐
#   file ──────┼── payload.zip ──┬── .zip  (the same zip, renamed)
#   .zip ──────┘                 ├── .iso  (ISO9660 with PAYLOAD.ZIP inside)
#   .iso/.dmg ── extract ────────┘── .dmg  (the same ISO bytes, .dmg extension)
#   .exe ── overlay ─────────────┘── .exe  (valid PE32 stub + zip overlay)
#                                └── .app  (the bundle unwrapped from the zip,
#                                           or a native macOS bundle around it)
#
# .dmg outside macOS is an ISO9660 image with a .dmg extension: hdiutil mounts
# it on a Mac because the contents, not the extension, decide. .exe outside
# Windows is a minimal valid PE32 (it runs, it just shows nothing and exits 0)
# with the payload appended as an overlay: any unzip that ignores the prefix,
# or `msoa convert app.exe -e zip`, recovers it.
#
# The wrappers are meant to look like they belong on the target system:
#
#   * a payload that already is a macOS .app is carried as that .app;
#   * anything else becomes a real .app bundle (Info.plist, PkgInfo, .icns
#     icon, a launcher that expands the payload and opens it natively) —
#     a Windows-built payload no longer arrives looking like a zip in a folder;
#   * a payload that already is a single Windows .exe is carried unchanged, so
#     the result runs natively on Windows instead of sitting behind a stub.
#
# Everything here is stdlib: ditto for zips (ships with macOS), perl for the
# ISO writer and the stub decoder (ships with macOS). No hdiutil, no mkisofs,
# no administrator, and — unlike translate — no macOS required.

MSOAg_CONV_STUB_B64="TVoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAQAAAAFBFAABMAQEAAAAAAAAAAAAAAAAA4AAPAQsBCQAAAgAA
ABAAAAAgAAAAEAAAABAAAAAgAAAAAEAAABAAAAACAAAEAAAAAAAAAAQAAAAAAAAA
ADAAAAACAAAAAAAAAgAAAAAAEAAAEAAAAAAQAAAQAAAAAAAAEAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAALnRleHQAAAAAAgAAABAAAAACAAAAAgAA
AAAAAAAAAAAAAAAAIAAAYAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAzwMMAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAA=="

msoa_convert_norm_ext() {
  local e="$1"
  case "$e" in
    .*) e="${e#?}" ;;
  esac
  printf '%s' "$e" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz'
}

msoa_convert_is_iso() {
  perl "$MSOAg_LIB/convert-iso.pl" is-iso "$1" >/dev/null 2>&1
}

# msoa_convert_exe_overlay <exe> <out.zip> — prints the overlay offset, or fails.
msoa_convert_exe_overlay() {
  perl -e '
    my ($in, $out) = @ARGV;
    open(my $fh, "<", $in) or exit(1);
    binmode($fh);
    local $/; my $d = <$fh>; close($fh);
    my $at = index($d, "PK\003\004");
    exit(1) if $at < 0;
    open(my $oh, ">", $out) or exit(1);
    binmode($oh);
    print {$oh} substr($d, $at);
    close($oh);
    print "$at\n";
  ' "$1" "$2" 2>/dev/null
}

msoa_convert_slug() { # <name> — a lowercase, dash-separated bundle-id fragment
  local s
  s=$(printf '%s' "$1" | LC_ALL=C tr 'A-Z' 'a-z' | LC_ALL=C tr -c 'a-z0-9' '-' | tr -d '\n')
  while [ "${s#-}" != "$s" ]; do s="${s#-}"; done
  while [ "${s%-}" != "$s" ]; do s="${s%-}"; done
  s=$(printf '%s' "$s" | tr -s '-')
  [ -n "$s" ] || s="transport"
  printf '%s' "$s"
}

# msoa_convert_single_exe <payload.zip> <tmpdir> — prints the .exe inside when
# the payload is exactly one top-level Windows executable, and nothing otherwise.
msoa_convert_single_exe() {
  local zip="$1" dir="$2" n f
  rm -rf "$dir"
  mkdir -p "$dir" || return 1
  ditto -x -k "$zip" "$dir" >/dev/null 2>&1 || return 1
  n=$(find "$dir" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l | tr -d ' ')
  [ "$n" = "1" ] || return 1
  f=$(find "$dir" -mindepth 1 -maxdepth 1 -type f 2>/dev/null)
  case "$f" in
    *.exe | *.EXE) printf '%s' "$f" ;;
    *) return 1 ;;
  esac
}

msoa_convert_safe_name() { # <name> — safe inside a shell double-quoted string
  printf '%s' "$1" | sed 's/["\\$`]//g'
}

msoa_convert_xml() {
  printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'
}

msoa_convert_icon() { # <out.icns> — the icon every MSoA wrapper ships with
  local src="$MSOAg_ROOT/data/AppIcon.icns"
  [ -f "$src" ] || return 1
  cp -p "$src" "$1"
}

# msoa_convert_app_bundle <final.app> <base> <payload.zip>
#
# Builds a genuine macOS bundle around a payload that is not itself a .app:
# Finder shows an icon, Get Info shows a name and a version, and double-click
# runs a launcher that expands the payload and opens it with Launch Services.
msoa_convert_app_bundle() {
  local final="$1" base="$2" payload="$3" name slug xml
  name=$(msoa_convert_safe_name "$base")
  [ -n "$name" ] || name="MSoA Transport"
  slug=$(msoa_convert_slug "$base")
  xml=$(msoa_convert_xml "$name")

  rm -rf "$final"
  mkdir -p "$final/Contents/MacOS" "$final/Contents/Resources" || return 1

  cat >"$final/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleDisplayName</key>
	<string>$xml</string>
	<key>CFBundleExecutable</key>
	<string>launcher</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>local.msoa.transport.$slug</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>$xml</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0</string>
	<key>CFBundleSignature</key>
	<string>????</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSApplicationCategoryType</key>
	<string>public.app-category.utilities</string>
	<key>LSMinimumSystemVersion</key>
	<string>10.13</string>
	<key>NSHighResolutionCapable</key>
	<true/>
</dict>
</plist>
PLIST
  printf 'APPL????' >"$final/Contents/PkgInfo" || return 1

  cat >"$final/Contents/MacOS/launcher" <<'LAUNCH'
#!/bin/bash
# MSoA transport launcher: opens the payload this bundle carries.
set -u
name="@@NAME@@"
resources="$(cd "$(dirname "$0")/../Resources" 2>/dev/null && pwd)"
payload="$resources/Payload.zip"
support="$HOME/Library/Application Support/MSoA/Wrappers/@@SLUG@@"

alert() {
  /usr/bin/osascript -e "display alert \"$name\" message \"$1\" as warning" >/dev/null 2>&1 || true
}

[ -f "$payload" ] || { alert "This app carries no payload."; exit 1; }

if [ ! -f "$support/.ready" ] || [ "$payload" -nt "$support/.ready" ]; then
  rm -rf "$support"
  mkdir -p "$support" || { alert "Cannot create $support"; exit 1; }
  /usr/bin/ditto -x -k "$payload" "$support" >/dev/null 2>&1 \
    || { alert "Cannot expand the payload."; exit 1; }
  /usr/bin/xattr -dr com.apple.quarantine "$support" >/dev/null 2>&1 || true
  /usr/bin/touch "$support/.ready"
fi

bundle="$(/usr/bin/find "$support" -maxdepth 3 -type d -name '*.app' 2>/dev/null | /usr/bin/head -n 1)"
if [ -n "$bundle" ]; then
  /usr/bin/xattr -dr com.apple.quarantine "$bundle" >/dev/null 2>&1 || true
  exec /usr/bin/open "$bundle"
fi

image="$(/usr/bin/find "$support" -maxdepth 2 -type f \( -name '*.dmg' -o -name '*.iso' \) 2>/dev/null | /usr/bin/head -n 1)"
if [ -n "$image" ]; then exec /usr/bin/open "$image"; fi

windows="$(/usr/bin/find "$support" -maxdepth 3 -type f -name '*.exe' 2>/dev/null | /usr/bin/head -n 1)"
if [ -n "$windows" ]; then
  alert "This payload is a Windows program. Open it on Windows, or carry it back with msoa convert."
  /usr/bin/open -R "$windows"
  exit 0
fi

first="$(/usr/bin/find "$support" -mindepth 1 -maxdepth 1 2>/dev/null | /usr/bin/head -n 1)"
if [ -n "$first" ]; then exec /usr/bin/open "$first"; fi
alert "This payload is empty."
exit 1
LAUNCH
  MSOAG_WRAP_NAME="$name" MSOAG_WRAP_SLUG="$slug" perl -pe '
    s/\@\@NAME\@\@/$ENV{MSOAG_WRAP_NAME}/g;
    s/\@\@SLUG\@\@/$ENV{MSOAG_WRAP_SLUG}/g;
  ' "$final/Contents/MacOS/launcher" >"$final/Contents/MacOS/launcher.tmp" \
    && mv "$final/Contents/MacOS/launcher.tmp" "$final/Contents/MacOS/launcher" \
    || return 1
  chmod 755 "$final/Contents/MacOS/launcher" || return 1

  msoa_convert_icon "$final/Contents/Resources/AppIcon.icns" \
    || msoa_note "no icon to copy (data/AppIcon.icns is missing); the bundle still works"
  cp -p "$payload" "$final/Contents/Resources/Payload.zip" || return 1
  {
    printf '%s — carried by MSoA convert.\n\n' "$name"
    printf 'This is a native macOS app bundle around a payload built for another\n'
    printf 'system. Double-click it: it expands Payload.zip into\n'
    printf '  ~/Library/Application Support/MSoA/Wrappers/%s\n' "$slug"
    printf 'and opens what it finds there with Launch Services.\n\n'
    printf 'Transport only: MSoA did not patch, lower or sign the payload.\n'
  } >"$final/Contents/Resources/README.txt" || return 1
  return 0
}

msoa_convert_stub_bytes() { # <out.exe-part>
  perl -e '
    use MIME::Base64;
    my ($stub_b64, $out) = @ARGV;
    $stub_b64 =~ s/\s+//g;
    open(my $oh, ">", $out) or die "cannot write $out: $!\n";
    binmode($oh);
    print {$oh} decode_base64($stub_b64);
    close($oh);
  ' "$MSOAg_CONV_STUB_B64" "$1" 2>/dev/null
}

msoa_convert_base() { # <input> — MyApp.app -> MyApp, foo-1.2.zip -> foo-1.2
  local b
  b=$(basename "$1")
  case "$b" in
    *.app | *.APP) b="${b%.*}" ;;
    *.zip | *.ZIP | *.iso | *.ISO | *.dmg | *.DMG | *.exe | *.EXE | *.msix | *.MSIX) b="${b%.*}" ;;
  esac
  printf '%s' "$b" | tr -d ':'
  [ -n "$b" ] || printf 'msoa-convert'
}

msoa_parse_convert_opts() {
  MSOAg_CONV_INPUT=""
  MSOAg_CONV_EXT=""
  MSOAg_CONV_OUTPUT=""
  MSOAg_CONV_FORCE=0
  MSOAg_CONV_DRY=0
  while [ $# -gt 0 ]; do
    case "$1" in
      -e | --to | --ext | --format)
        shift
        [ $# -gt 0 ] || msoa_die "convert: $1 needs a value (e.g. -e dmg)"
        MSOAg_CONV_EXT=$(msoa_convert_norm_ext "$1")
        ;;
      -e=* | --to=* | --ext=* | --format=*)
        MSOAg_CONV_EXT=$(msoa_convert_norm_ext "${1#*=}")
        ;;
      --output | -o)
        shift
        [ $# -gt 0 ] || msoa_die "convert: --output needs a directory"
        MSOAg_CONV_OUTPUT="$1"
        ;;
      --output=*) MSOAg_CONV_OUTPUT="${1#*=}" ;;
      --force | -f) MSOAg_CONV_FORCE=1 ;;
      --dry-run | -n) MSOAg_CONV_DRY=1 ;;
      -h | --help) msoa_cmd_help convert; exit 0 ;;
      -*) msoa_die "unknown option: $1 (see: msoa help convert)" ;;
      *)
        [ -z "$MSOAg_CONV_INPUT" ] || msoa_die "convert takes one input at a time"
        MSOAg_CONV_INPUT="$1"
        ;;
    esac
    shift
  done
  [ -n "$MSOAg_CONV_INPUT" ] || msoa_die "usage: msoa convert <input> -e <zip|iso|dmg|exe|app> [--output DIR]"
  [ -n "$MSOAg_CONV_EXT" ] || msoa_die "convert needs -e <zip|iso|dmg|exe|app> (e.g. msoa convert App.app -e dmg)"
  case "$MSOAg_CONV_EXT" in
    zip | iso | dmg | exe | app) ;;
    *) msoa_die "convert: unsupported format '$MSOAg_CONV_EXT' (use: zip, iso, dmg, exe, app)" ;;
  esac
}

msoa_convert_payload() { # <input> <tmpdir> — sets MSOAg_CONV_PAYLOAD to a .zip
  local input="$1" tmp="$2" payload
  payload="$tmp/payload.zip"
  MSOAg_CONV_PAYLOAD=""
  if [ -d "$input" ]; then
    ditto -c -k --sequesterRsrc --keepParent "$input" "$payload" 2>/dev/null \
      || msoa_die "could not zip $(basename "$input")"
    MSOAg_CONV_PAYLOAD="$payload"
    return 0
  fi
  [ -f "$input" ] || msoa_die "no such file or directory: $input"
  case "$input" in
    *.zip | *.ZIP)
      cp -p "$input" "$payload" || msoa_die "could not read $input"
      ;;
    *.iso | *.ISO | *.dmg | *.DMG)
      if msoa_convert_is_iso "$input"; then
        mkdir -p "$tmp/iso" || msoa_die "cannot stage the image"
        perl "$MSOAg_LIB/convert-iso.pl" extract "$input" "$tmp/iso" >/dev/null 2>&1 \
          || msoa_die "could not read $(basename "$input")"
        if [ -f "$tmp/iso/PAYLOAD.ZIP" ]; then
          cp -p "$tmp/iso/PAYLOAD.ZIP" "$payload" || msoa_die "could not read the payload"
        else
          ditto -c -k --sequesterRsrc --keepParent "$tmp/iso" "$payload" 2>/dev/null \
            || msoa_die "could not zip the image contents"
        fi
      else
        msoa_note "not an ISO9660 image: carrying $(basename "$input") as a single file"
        rm -rf "$tmp/single" && mkdir -p "$tmp/single" || msoa_die "cannot stage the input"
        cp -p "$input" "$tmp/single/" || msoa_die "could not read $input"
        ditto -c -k --sequesterRsrc --keepParent "$tmp/single/$(basename "$input")" "$payload" 2>/dev/null \
          || msoa_die "could not zip $(basename "$input")"
      fi
      ;;
    *.exe | *.EXE)
      if msoa_convert_exe_overlay "$input" "$payload" >/dev/null 2>&1; then
        msoa_note "found the zip overlay inside $(basename "$input")"
      else
        rm -rf "$tmp/single" && mkdir -p "$tmp/single" || msoa_die "cannot stage the input"
        cp -p "$input" "$tmp/single/" || msoa_die "could not read $input"
        ditto -c -k --sequesterRsrc --keepParent "$tmp/single/$(basename "$input")" "$payload" 2>/dev/null \
          || msoa_die "could not zip $(basename "$input")"
      fi
      ;;
    *)
      case "$(head -c 4 "$input" 2>/dev/null)" in
        'PK'*) cp -p "$input" "$payload" || msoa_die "could not read $input" ;;
        *)
          rm -rf "$tmp/single" && mkdir -p "$tmp/single" || msoa_die "cannot stage the input"
          cp -p "$input" "$tmp/single/" || msoa_die "could not read $input"
          ditto -c -k --sequesterRsrc --keepParent "$tmp/single/$(basename "$input")" "$payload" 2>/dev/null \
            || msoa_die "could not zip $(basename "$input")"
          ;;
      esac
      ;;
  esac
  MSOAg_CONV_PAYLOAD="$payload"
}

msoa_cmd_convert() {
  local input base outdir final tmp vol readme
  msoa_parse_convert_opts "$@"
  input="$MSOAg_CONV_INPUT"

  outdir="${MSOAg_CONV_OUTPUT:-$MSOAg_DEFAULT_OUTPUT}"
  # shellcheck disable=SC2088 # the literal ~/ prefix is matched on purpose, then expanded by hand
  case "$outdir" in
    "~/"*) outdir="$HOME/${outdir#\~/}" ;;
    "~") outdir="$HOME" ;;
  esac
  base=$(msoa_convert_base "$input")
  case "$MSOAg_CONV_EXT" in
    zip) final="$outdir/$base.zip" ;;
    iso) final="$outdir/$base.iso" ;;
    dmg) final="$outdir/$base.dmg" ;;
    exe) final="$outdir/$base.exe" ;;
    app) final="$outdir/$base.app" ;;
  esac

  msoa_report_begin "$input"
  msoa_heading "MSoA convert"
  msoa_field "input" "$input"
  msoa_field "format" "$MSOAg_CONV_EXT"
  msoa_field "output" "$final"
  msoa_note "transport only: bytes are carried over, nothing is patched or signed"

  if [ "$MSOAg_CONV_DRY" = "1" ]; then
    msoa_say ""
    msoa_note "dry run: nothing was written"
    msoa_note "would carry $(basename "$input") to a .$MSOAg_CONV_EXT wrapper"
    msoa_report_end "dry-run"
    return 0
  fi

  if [ -e "$final" ] && [ "$MSOAg_CONV_FORCE" != "1" ]; then
    msoa_report_end "failed: output exists"
    msoa_die "already exists: $final (use --force to replace it)"
  fi

  tmp=$(msoa_tmpdir)
  msoa_step "carrying the payload"
  msoa_convert_payload "$input" "$tmp"
  [ -n "$MSOAg_CONV_PAYLOAD" ] && [ -f "$MSOAg_CONV_PAYLOAD" ] \
    || msoa_die "could not stage the payload"
  msoa_ok "payload zipped ($(wc -c <"$MSOAg_CONV_PAYLOAD" | tr -d ' ') bytes)"

  msoa_step "writing the .$MSOAg_CONV_EXT wrapper"
  mkdir -p "$(dirname "$final")" || msoa_die "cannot create $(dirname "$final")"
  [ -e "$final" ] && rm -rf "$final"

  case "$MSOAg_CONV_EXT" in
    zip)
      cp -p "$MSOAg_CONV_PAYLOAD" "$final" || msoa_die "could not write $final"
      ;;
    iso | dmg)
      vol=$(printf '%s' "$base" | tr 'abcdefghijklmnopqrstuvwxyz' 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' | tr -cd 'A-Z0-9_' | cut -c1-16)
      [ -n "$vol" ] || vol="MSOA"
      perl "$MSOAg_LIB/convert-iso.pl" create "$final" "$MSOAg_CONV_PAYLOAD" "$vol" >/dev/null 2>&1 \
        || msoa_die "could not write $final"
      if [ "$MSOAg_CONV_EXT" = "dmg" ]; then
        msoa_note "a .dmg outside macOS is ISO9660 content with a .dmg extension: it mounts on a Mac"
      fi
      ;;
    exe)
      if carried=$(msoa_convert_single_exe "$MSOAg_CONV_PAYLOAD" "$tmp/exe"); then
        cp -p "$carried" "$final" || msoa_die "could not write $final"
        msoa_ok "the payload already is a Windows executable: carried unchanged"
        msoa_note "it runs natively on Windows, with no stub in front of it"
      else
        msoa_convert_stub_bytes "$tmp/stub.bin" || msoa_die "could not build the exe wrapper"
        cat "$tmp/stub.bin" "$MSOAg_CONV_PAYLOAD" >"$final" || msoa_die "could not write $final"
        msoa_note "a .exe outside Windows is a valid PE32 stub with the payload as overlay: unzip it or run msoa convert app.exe -e zip"
      fi
      ;;
    app)
      rm -rf "$tmp/unzip"
      mkdir -p "$tmp/unzip" || msoa_die "cannot stage the payload"
      ditto -x -k "$MSOAg_CONV_PAYLOAD" "$tmp/unzip" 2>/dev/null \
        || msoa_die "could not unzip the payload"
      if msoa_is_app_bundle "$tmp/unzip"; then
        rm -rf "$final"
        ditto "$tmp/unzip" "$final" || msoa_die "could not write $final"
      else
        app=$(msoa_find_app_dir "$tmp/unzip" 2>/dev/null) || app=""
        if [ -n "$app" ]; then
          rm -rf "$final"
          ditto "$app" "$final" || msoa_die "could not write $final"
        else
          rm -rf "$final-tmp"
          if msoa_convert_app_bundle "$final-tmp" "$base" "$MSOAg_CONV_PAYLOAD"; then
            mv "$final-tmp" "$final" || msoa_die "could not write $final"
            msoa_ok "built a native macOS bundle around the payload"
            msoa_note "Finder shows an icon; double-click expands the payload and opens it"
          else
            rm -rf "$final-tmp"
            msoa_report_end "failed: could not build the bundle"
            msoa_die "could not build a macOS bundle for $(basename "$input")"
          fi
        fi
      fi
      ;;
  esac

  case "$MSOAg_CONV_EXT" in
    app) [ -d "$final" ] || msoa_die "could not write $final" ;;
    *) [ -f "$final" ] || msoa_die "could not write $final" ;;
  esac

  msoa_report_end "converted"
  msoa_heading "Result"
  msoa_field "converted" "$final"
  msoa_field "format" "$MSOAg_CONV_EXT"
  [ -n "$MSOAg_LAST_REPORT" ] && msoa_field "report" "$MSOAg_LAST_REPORT"
  msoa_say ""
  msoa_say "  Back again with:  msoa convert \"$final\" -e zip"
  return 0
}
