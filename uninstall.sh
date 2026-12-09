#!/bin/bash
#
# MSoA uninstaller.
#
#   curl -fsSL https://raw.githubusercontent.com/ciao22king/MSoA/main/uninstall.sh | bash
#   ./uninstall.sh --purge

set -o pipefail

MSOA_PREFIX="${MSOA_PREFIX:-}"
purge=0

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix)
      shift
      MSOA_PREFIX="${1:-}"
      ;;
    --prefix=*) MSOA_PREFIX="${1#*=}" ;;
    --purge) purge=1 ;;
    -h | --help)
      printf 'usage: uninstall.sh [--prefix DIR] [--purge]\n'
      exit 0
      ;;
    *)
      printf 'msoa-uninstall: unknown argument: %s\n' "$1" >&2
      exit 64
      ;;
  esac
  shift
done

if [ -z "$MSOA_PREFIX" ]; then
  for candidate in /usr/local "$HOME/.local"; do
    if [ -f "$candidate/share/msoa/bin/msoa" ]; then
      MSOA_PREFIX="$candidate"
      break
    fi
  done
fi

# Refuse a root prefix: lib would be /share/msoa and the link /bin/msoa.
# Strip every trailing slash first, so "///" becomes empty and is refused
# here instead of falling through to the not-installed message.
while [ "$MSOA_PREFIX" != "${MSOA_PREFIX%/}" ]; do MSOA_PREFIX="${MSOA_PREFIX%/}"; done
if [ -z "$MSOA_PREFIX" ]; then
  printf 'msoa-uninstall: --prefix must not be the filesystem root\n' >&2
  exit 1
fi

if [ -z "$MSOA_PREFIX" ] || [ ! -d "$MSOA_PREFIX/share/msoa" ]; then
  printf 'msoa-uninstall: MSoA is not installed in /usr/local or ~/.local\n' >&2
  printf 'msoa-uninstall: pass --prefix DIR if you installed it elsewhere\n' >&2
  exit 1
fi

printf 'Removing %s/share/msoa\n' "$MSOA_PREFIX"
rm -rf "${MSOA_PREFIX:?}/share/msoa" || exit 1
rm -f "$MSOA_PREFIX/bin/msoa" || exit 1

state="$HOME/Library/Application Support/MSoA"
if [ "$purge" = "1" ]; then
  rm -rf "$state" 2>/dev/null || true
  printf 'Removed reports in %s\n' "$state"
else
  printf 'Kept reports in %s (use --purge to remove them)\n' "$state"
fi

printf 'MSoA uninstalled.\n'
