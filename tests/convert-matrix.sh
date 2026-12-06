#!/bin/bash
#
# MSoA convert round-trip matrix.
#
# `msoa convert` promises that the bytes survive any container change, on any
# host. This test takes one payload and walks every ordered pair of containers
# (zip, iso, dmg, exe, app), converting there and back and comparing the tree
# that comes out with the tree that went in. It is the cross-OS matrix the
# README roadmap asks for, runnable on macOS and on Linux (the suite's ditto
# stub stands in for the one macOS tool convert needs).
#
#   ./tests/convert-matrix.sh

set -o pipefail

root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-convmatrix.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

MSOA="$root/bin/msoa"
export MSOA_STATE_DIR="$work/state"
export MSOAg_STATE_DIR="$work/state"
export MSOA_ALLOW_UNSUPPORTED=1
export MSOA_LANG=en
export MSOA_OS_VERSION="${MSOA_OS_VERSION:-10.15.7}"
export MSOA_ARCH="${MSOA_ARCH:-x86_64}"
export MSOA_PLISTBUDDY="$root/tests/stubs/PlistBuddy"

# convert only needs ditto; on a non-macOS host use the suite's stub.
if ! command -v ditto >/dev/null 2>&1; then
  mkdir -p "$work/bin"
  ln -s "$root/tests/stubs/ditto" "$work/bin/ditto"
  PATH="$work/bin:$PATH"
fi

pass=0
fail=0

check() { # <0|1> <description>
  if [ "$1" = "1" ]; then
    printf 'PASS  %s\n' "$2"
    pass=$((pass + 1))
  else
    printf 'FAIL  %s\n' "$2"
    fail=$((fail + 1))
  fi
}

# only_of <dir> <suffix> — the single matching path, or nothing
only_of() {
  local d="$1" out=""
  set -- "$d"/*."$2"
  [ -e "$1" ] && out="$1"
  printf '%s' "$out"
}

extract() { # <zip> <dir>
  rm -rf "$2"
  mkdir -p "$2" || return 1
  unzip -qq "$1" -d "$2" >/dev/null 2>&1
}

# --- the payload ----------------------------------------------------------

payload="$work/payload"
mkdir -p "$payload/bin" "$payload/nested/deep" \
  || { printf 'FAIL  cannot create the payload\n'; exit 1; }
printf 'hello from MSoA\n' >"$payload/readme.txt"
printf '#!/bin/sh\necho tool\n' >"$payload/bin/tool"
chmod +x "$payload/bin/tool"
printf 'x\000y\001z\n' >"$payload/nested/deep/data.bin"
printf 'spaces are fine\n' >"$payload/with space.txt"

zip_canon="$work/canon"
mkdir -p "$zip_canon"
"$MSOA" convert "$payload" -e zip --output "$zip_canon" --force >/dev/null 2>&1 \
  || { printf 'FAIL  cannot stage the payload\n'; exit 1; }
canon_zip=$(only_of "$zip_canon" zip)
[ -n "$canon_zip" ] || { printf 'FAIL  no canonical zip\n'; exit 1; }
extract "$canon_zip" "$work/tree-canon" \
  || { printf 'FAIL  cannot expand the canonical zip\n'; exit 1; }

# --- sources: the payload carried in each container -----------------------

sources=""
for fmt in zip iso dmg exe app; do
  out="$work/src/$fmt"
  if "$MSOA" convert "$payload" -e "$fmt" --output "$out" --force >/dev/null 2>&1; then
    if [ "$fmt" = "app" ]; then
      made=$(set -- "$out"/*.app; [ -e "$1" ] && printf '%s' "$1")
    else
      made=$(only_of "$out" "$fmt")
    fi
  else
    made=""
  fi
  if [ -n "$made" ]; then
    sources="$sources $fmt"
    eval "SRC_$fmt=\$made"
  else
    printf 'FAIL  cannot build the %s source\n' "$fmt"
    fail=$((fail + 1))
  fi
done

# --- every ordered pair ---------------------------------------------------

set -- $sources
for srcfmt in "$@"; do
  eval "src=\$SRC_$srcfmt"

  # what this container carries, as a tree
  rm -rf "$work/canon-src"
  mkdir -p "$work/canon-src"
  "$MSOA" convert "$src" -e zip --output "$work/canon-src" --force >/dev/null 2>&1
  cz=$(only_of "$work/canon-src" zip)
  if [ -z "$cz" ] || ! extract "$cz" "$work/tree-src"; then
    check 0 "$srcfmt -> zip (baseline)"
    continue
  fi

  for tgt in zip iso dmg exe; do
    out="$work/out/$srcfmt-$tgt"
    made=""
    if "$MSOA" convert "$src" -e "$tgt" --output "$out" --force >/dev/null 2>&1; then
      made=$(only_of "$out" "$tgt")
    fi
    ok=0
    if [ -n "$made" ]; then
      back="$work/back/$srcfmt-$tgt"
      if "$MSOA" convert "$made" -e zip --output "$back" --force >/dev/null 2>&1; then
        bz=$(only_of "$back" zip)
        if [ -n "$bz" ] && extract "$bz" "$work/tree-back" &&
          diff -r "$work/tree-src" "$work/tree-back" >/dev/null 2>&1; then
          ok=1
        fi
      fi
    fi
    check "$ok" "convert $srcfmt -> $tgt -> zip keeps the payload"
  done

  # .app is the one target that wraps rather than copies: the bundle has to be
  # a real one and its Payload.zip has to expand to the same tree.
  out="$work/out/$srcfmt-app"
  made=""
  "$MSOA" convert "$src" -e app --output "$out" --force >/dev/null 2>&1 &&
    made=$(set -- "$out"/*.app; [ -e "$1" ] && printf '%s' "$1")
  ok=0
  if [ -n "$made" ]; then
    # (the ditto stub used off macOS does not carry file modes, so the launcher
    # is checked for presence here; smoke.sh checks that it is executable)
    if [ -f "$made/Contents/Info.plist" ] && [ -f "$made/Contents/PkgInfo" ] &&
      [ -f "$made/Contents/MacOS/launcher" ]; then
      if [ -f "$made/Contents/Resources/Payload.zip" ]; then
        if extract "$made/Contents/Resources/Payload.zip" "$work/tree-app"; then
          # the bundle carries this source's tree, or — when the source is
          # itself a wrapper — the payload it was built around
          diff -r "$work/tree-src" "$work/tree-app" >/dev/null 2>&1 && ok=1
          [ "$ok" = "1" ] ||
            diff -r "$work/tree-canon" "$work/tree-app" >/dev/null 2>&1 && ok=1
        fi
      elif [ -d "$work/tree-src/$(basename "$made")" ] &&
        diff -r "$work/tree-src/$(basename "$made")" "$made" >/dev/null 2>&1; then
        # a payload that already is a .app is carried as that .app
        ok=1
      elif diff -r "$work/tree-src" "$made" >/dev/null 2>&1; then
        ok=1
      fi
    fi
  fi
  check "$ok" "convert $srcfmt -> app builds a bundle around the payload"
done

# --- summary --------------------------------------------------------------

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ] || exit 1
