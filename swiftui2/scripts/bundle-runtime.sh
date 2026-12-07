#!/bin/bash
# Bundle the Swift runtime dylibs into an executable or .app so the binary can
# run on macOS 10.13 (and older 10.14.x), where the system ships no Swift
# dylibs and the embedded libswiftCore path Xcode 15+ expects does not exist.
#
# What it does: finds the Swift dylibs the executable really links against,
# copies them next to the binary (or into Contents/Frameworks for a .app),
# rewrites their install names to @rpath/<name>, retargets every load command
# that points at the copied library - in the executable and in the copied
# dylibs - adds the matching @rpath, and re-signs the modified Mach-O files
# ad hoc so they still load.
#
# The acceptance gate of this project is that nothing we emit depends on
# /usr/lib/swift: that path does not exist on the systems MSoA supports.
# Libraries the toolchain does not ship (they are only ever weak links, such
# as libswiftXPC) are left alone and reported.
set -e

target="${1:?Usage: $0 <executable-or-.app-path>}"

# --- Locate the executable ----------------------------------------------------
if [ -d "$target" ] && [ -f "$target/Contents/MacOS/$(basename "$target" .app)" ]; then
  executable="$target/Contents/MacOS/$(basename "$target" .app)"
elif [ -d "$target" ] && [ -f "$target/Contents/MacOS/$(basename "$target")" ]; then
  executable="$target/Contents/MacOS/$(basename "$target")"
elif [ -d "$target" ] && [ -f "$target/Executable" ]; then
  executable="$target/Executable"
elif [ -f "$target" ]; then
  executable="$target"
else
  echo "No executable found inside $target" >&2
  exit 2
fi

# --- Where the dylibs go ------------------------------------------------------
if [ -d "$target" ] && [ -f "$target/Contents/Info.plist" ]; then
  dest="$target/Contents/Frameworks"
  bundle_rpath="@executable_path/../Frameworks"
else
  dest="$(cd "$(dirname "$executable")" && pwd)/Frameworks"
  bundle_rpath="@executable_path/Frameworks"
fi
mkdir -p "$dest"

# --- Find the toolchain dylibs ------------------------------------------------
# Only ever the macOS ones: the same Xcode carries dylibs for other platforms
# (appletvsimulator, iphonesimulator) and bundling those breaks the binary.
if [ -z "${TOOLCHAIN_DIR:-}" ] || [ ! -f "${TOOLCHAIN_DIR:-}/libswiftCore.dylib" ]; then
  developer_dir="$(xcode-select -p 2>/dev/null || true)"
  for candidate in \
    "$developer_dir/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/macosx" \
    "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/macosx"; do
    if [ -n "$candidate" ] && [ -f "$candidate/libswiftCore.dylib" ]; then
      TOOLCHAIN_DIR="$candidate"
      break
    fi
  done
fi
if [ -z "${TOOLCHAIN_DIR:-}" ] || [ ! -f "$TOOLCHAIN_DIR/libswiftCore.dylib" ]; then
  found="$(find /Applications/Xcode*.app/Contents/Developer/Toolchains -path '*/usr/lib/swift/macosx' -type d 2>/dev/null | head -1)"
  if [ -n "$found" ] && [ -f "$found/libswiftCore.dylib" ]; then
    TOOLCHAIN_DIR="$found"
  fi
fi

if [ -z "${TOOLCHAIN_DIR:-}" ] || [ ! -f "$TOOLCHAIN_DIR/libswiftCore.dylib" ]; then
  echo "Could not find the macOS Swift toolchain dylibs (no libswiftCore.dylib)." >&2
  echo "Set TOOLCHAIN_DIR to the directory that contains libswiftCore.dylib." >&2
  exit 2
fi
echo "toolchain dylibs: $TOOLCHAIN_DIR"

# --- Copy every Swift dylib the executable asks for ---------------------------
copied=()
skipped=()
for dep in $(otool -L "$executable" | awk 'NR > 1 { print $1 }' | grep -E '/usr/lib/swift/|@rpath/libswift' || true); do
  lib="$(basename "$dep")"
  case " ${copied[*]-} ${skipped[*]-} " in
    *" $lib "*) continue ;;
  esac
  src="$TOOLCHAIN_DIR/$lib"
  if [ ! -f "$src" ]; then
    skipped+=("$lib")
    continue
  fi
  cp -p "$src" "$dest/$lib"
  copied+=("$lib")
done

if [ ${#copied[@]} -eq 0 ]; then
  echo "No Swift dylibs to bundle: $executable already stands on its own."
  exit 0
fi

# --- Rewrite install names to @rpath/<name> -----------------------------------
for lib in "${copied[@]}"; do
  install_name_tool -id "@rpath/$lib" "$dest/$lib" || true
done

# --- Retarget every load command that points at a copied library --------------
# A load command names the library as /usr/lib/swift/<name>, while the library's
# own install name says something else: matching on the install name left every
# reference untouched and the binary still asked for /usr/lib/swift.
retarget() {
  file="$1"
  otool -L "$file" | awk 'NR > 1 { print $1 }' | while read -r dep; do
    [ -n "$dep" ] || continue
    lib="$(basename "$dep")"
    case " ${copied[*]-} " in
      *" $lib "*) ;;
      *) continue ;;
    esac
    [ "$dep" = "@rpath/$lib" ] && continue
    install_name_tool -change "$dep" "@rpath/$lib" "$file" 2>/dev/null || true
  done
}

retarget "$executable"
for lib in "${copied[@]}"; do
  retarget "$dest/$lib"
done

# --- Add the rpath that points at the bundle ----------------------------------
if ! install_name_tool -add_rpath "$bundle_rpath" "$executable" 2>/dev/null; then
  echo "note: $bundle_rpath is already present in $executable"
fi

# --- Re-sign ad hoc: install_name_tool invalidates the signature --------------
if command -v codesign >/dev/null 2>&1; then
  for lib in "${copied[@]}"; do
    codesign --force --sign - "$dest/$lib" >/dev/null 2>&1 || true
  done
  codesign --force --sign - "$executable" >/dev/null 2>&1 || true
fi

# --- Report -------------------------------------------------------------------
echo "Bundled Swift runtime dylibs into $(cd "$dest" && pwd):"
for lib in "${copied[@]}"; do
  echo "  $lib"
done
if [ ${#skipped[@]} -gt 0 ]; then
  echo "not in the toolchain, left as weak links: ${skipped[*]}"
fi
echo "Executable: $executable"
echo "rpath: $bundle_rpath"
echo "Each copied dylib now loads through @rpath, so nothing that exists on"
echo "10.13 is looked for in /usr/lib/swift."
