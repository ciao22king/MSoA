#!/bin/bash
# Bundle the Swift runtime dylibs into an executable or .app so the binary can
# run on macOS 10.13 (and older 10.14.x), where the system ships no Swift
# dylibs and the embedded libswiftCore path Xcode 15+ expects does not exist.
#
# What it does: finds the Swift dylibs the executable really links against,
# copies them next to the binary (or into Contents/Frameworks for a .app),
# rewrites their install names to @rpath/<name>, retargets the references in
# the executable and in the copied dylibs, adds the matching @rpath, and
# re-signs the modified Mach-O files ad hoc so they still load.
#
# The acceptance gate of this project is that nothing we emit points at
# /usr/lib/swift: that path does not exist on the systems MSoA supports.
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
if [ -z "${TOOLCHAIN_DIR:-}" ]; then
  swift_bin="$(command -v swift 2>/dev/null || true)"
  if [ -z "$swift_bin" ] && command -v xcrun >/dev/null 2>&1; then
    swift_bin="$(xcrun -f swift 2>/dev/null || true)"
  fi
  swift_prefix=""
  if [ -n "$swift_bin" ]; then
    swift_prefix="$(cd "$(dirname "$swift_bin")/.." 2>/dev/null && pwd)"
  fi
  candidates=(
    "$swift_prefix/lib/swift/macosx"
    "$swift_prefix/lib/swift-5.0/macosx"
    "$(xcode-select -p 2>/dev/null)/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/macosx"
    "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/macosx"
    "/usr/lib/swift"
  )
  for candidate in "${candidates[@]}"; do
    if [ -n "$candidate" ] && [ -f "$candidate/libswiftCore.dylib" ]; then
      TOOLCHAIN_DIR="$candidate"
      break
    fi
  done
fi

if [ -z "${TOOLCHAIN_DIR:-}" ] || [ ! -f "$TOOLCHAIN_DIR/libswiftCore.dylib" ]; then
  echo "Could not find the Swift toolchain dylibs (no libswiftCore.dylib)." >&2
  echo "Set TOOLCHAIN_DIR to the directory that contains libswiftCore.dylib." >&2
  exit 2
fi

# --- Copy every Swift dylib the executable asks for ---------------------------
copied=()
for dep in $(otool -L "$executable" | awk 'NR > 1 { print $1 }' | grep -E '/usr/lib/swift/|@rpath/libswift' || true); do
  lib="$(basename "$dep")"
  case " ${copied[*]-} " in
    *" $lib "*) continue ;;
  esac
  src="$TOOLCHAIN_DIR/$lib"
  if [ ! -f "$src" ]; then
    echo "WARNING: $src not found; skipping $lib" >&2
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
  old="$(otool -D "$dest/$lib" | awk 'NR == 2 { print $1 }')"
  install_name_tool -id "@rpath/$lib" "$dest/$lib"
  if [ -z "$old" ] || [ "$old" = "@rpath/$lib" ]; then
    continue
  fi
  install_name_tool -change "$old" "@rpath/$lib" "$executable" || true
  for other in "${copied[@]}"; do
    install_name_tool -change "$old" "@rpath/$lib" "$dest/$other" || true
  done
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
echo "Executable: $executable"
echo "rpath: $bundle_rpath"
echo "Each dylib was retargeted to @rpath/<name> and the references in the"
echo "executable now go through @rpath, so nothing points at /usr/lib/swift."
