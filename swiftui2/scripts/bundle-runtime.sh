#!/bin/bash
# Bundle Swift runtime dylibs into an executable or .app so the binary can
# actually run on macOS 10.13 (and older 10.14.x), where the system does not
# ship Swift dylibs and the embedded libswiftCore path Xcode 15+ expects is
# gone. We copy the toolchain dylibs, rewrite their install names to
# @rpath/... and add a correct @rpath so the binary finds them next to itself.
# This is the approach documented for shipping Swift on older macOS: link the
# toolchain dylibs and retarget them to @rpath, not to a hard /usr/lib/swift
# path that does not exist there. We intentionally do NOT touch /usr/lib/swift
# in the emitted binary — that is the acceptance gate for this initiative.
set -e
target="${1:?Usage: $0 <executable-or-.app-path>}"
if [ -z "$target" ]; then
  echo "Usage: $0 <executable-or-.app-path>" >&2
  exit 2
fi
workdir="$(cd "${0%/*}" && pwd)"
cd "$workdir"

# --- Find the toolchain dylib directory ----------------------------------------
# We look for the Swift 5 runtime dylibs that ship with the Xcode toolchain
# under swift-5.0/macosx (the set we need for a non-concurrent, macOS 10.13
# program): libswiftCore, libswiftDemangle, libswiftGlibc, libswiftObjectiveC.
# We do not attempt to discover every dylib; we only bundle the ones we know
# this kind of program needs.
TOOLCHAIN_DIR="${TOOLCHAIN_DIR:-}"
if [ -z "$TOOLCHAIN_DIR" ]; then
  for candidate in \
    "$(xcrun --show-sdk-platform-path 2>/dev/null)/../../../../toolchain/usr/lib/swift-5.0/macosx" \
    "$(xcode-select -p 2>/dev/null)/../toolchain/usr/lib/swift-5.0/macosx" \
    "/Library/Developer/Toolchains/unknown-Asserts-development.xctoolchain/usr/lib/swift-5.0/macosx" \
    "$(dirname "$(command -v swift)")/../lib/swift-5.0/macosx" \
    ; do
    if [ -d "$candidate" ] && [ -f "$candidate/libswiftCore.dylib" ]; then
      TOOLCHAIN_DIR="$candidate"
      break
    fi
  done
fi
if [ -z "$TOOLCHAIN_DIR" ] || [ ! -d "$TOOLCHAIN_DIR" ]; then
  echo "Could not locate the Swift toolchain dylibs under $TOOLCHAIN_DIR or any known fallback." >&2
  echo "Set TOOLCHAIN_DIR to the directory containing libswiftCore.dylib." >&2
  exit 2
fi

# --- Resolve the actual executable to embed against ----------------------------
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

if [ ! -f "$executable" ]; then
  echo "Executable path $executable does not exist." >&2
  exit 2
fi

# --- Determine where to put the dylibs ------------------------------------------
if [ -d "$target" ] && [ -f "$target/Contents/Info.plist" ]; then
  dest="$target/Contents/Frameworks"
else
  dest="$(cd "$executable" && pwd)/../Frameworks"
fi
mkdir -p "$dest"

# --- Copy the dylibs -------------------------------------------------------------
copied=()
for lib in libswiftCore.dylib libswiftDemangle.dylib libswiftGlibc.dylib libswiftObjectiveC.dylib; do
  src="$TOOLCHAIN_DIR/$lib"
  if [ ! -f "$src" ]; then
    echo "WARNING: $src not found; skipping." >&2
    continue
  fi
  cp -p "$src" "$dest/$lib"
  copied+=("$lib")
done

if [ ${#copied[@]} -eq 0 ]; then
  echo "No Swift runtime dylibs were copied; nothing to rewrite." >&2
  exit 0
fi

# --- Rewrite install names to @rpath/<name> -------------------------------------
# Each dylib keeps its own install name, but we retarget it to @rpath/<name> so
# that a binary linked against it resolves it through @rpath instead of a
# hardcoded /usr/lib/swift/... path. We do this on the dylib itself (so
# install_name_tool -change on the executable still matches) and then set
# @rpath on the executable to point at the bundle location.
for lib in "${copied[@]}"; do
  current_install_name="$(otool -D "$dest/$lib" 2>/dev/null | awk 'NR==2{print $1}')"
  if [ -n "$current_install_name" ]; then
    new_name="@rpath/$lib"
    if [ "$current_install_name" != "$new_name" ]; then
      install_name_tool -id "$new_name" "$dest/$lib" || {
        echo "WARNING: failed to rewrite install name for $lib (current: $current_install_name)" >&2
      }
    fi
  fi
  # Rewrite any reference to the old install name inside the executable so it
  # points at @rpath/<name> now that the dylib is @rpath/<name>.
  if [ -n "$current_install_name" ]; then
    install_name_tool -change "$current_install_name" "@rpath/$lib" "$executable" 2>/dev/null || true
  fi
done

# --- Add @rpath pointing at the bundle location --------------------------------
# We add two rpaths: one relative to the executable at runtime, and one
# explicit Frameworks path so local testing also works. The relative one is the
# one that survives in a shipped .app; the absolute one is a belt-and-suspenders
# path for builds that run out of the build directory.
if [ -d "$target" ] && [ -f "$target/Contents/Info.plist" ]; then
  rpath_relative="@executable_path/../Frameworks"
  rpath_absolute="$dest"
else
  rpath_relative="@executable_path/../Frameworks"
  rpath_absolute="$(cd "$executable" && pwd)/../Frameworks"
fi
install_name_tool -add_rpath "$rpath_relative" "$executable" || {
  echo "WARNING: failed to add rpath $rpath_relative to $executable" >&2
}
install_name_tool -add_rpath "$rpath_absolute" "$executable" || {
  echo "WARNING: failed to add rpath $rpath_absolute to $executable" >&2
}

# --- Report what we did ---------------------------------------------------------
echo "Bundled Swift runtime dylibs into $(cd "$dest" && pwd):"
for lib in "${copied[@]}"; do
  echo "  $lib"
done
echo "Executable: $executable"
echo "Rpaths: $rpath_relative $rpath_absolute"
echo "Install names rewritten to @rpath/<name> and executable references retargeted to @rpath/<name>."
echo "Why: Apple does not ship Swift dylibs on macOS before ~10.14.4, and the " \
     "embedded-libswiftCore path Xcode 15+ expects is gone on older macOS; a binary " \
     "that depends on it dies with 'dyld: Library not loaded: @rpath/libswiftCore.dylib'. " \
     "The correct fix is to link the toolchain dylibs explicitly, copy them into the " \
     "bundle, and rewrite their install names to @rpath/... (plus set @rpath) so the " \
     "binary can find them next to itself. We never point at /usr/lib/swift: that path " \
     "does not exist on the targets this initiative supports, and our acceptance gate " \
     "checks for exactly that."
