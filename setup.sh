#!/bin/bash
#
# MSoA setup — the one entry point every package manager calls.
#
#   brew install --build-from-source ./packaging/homebrew/msoa.rb
#   winget install --manifest packaging/winget      (see setup.ps1 / setup.bat)
#   curl -fsSL https://raw.githubusercontent.com/ciao22king/MSoA/main/setup.sh | bash
#
# What it does: puts the tree under <prefix>/share/msoa, links <prefix>/bin/msoa,
# and stops there. It is safe to run twice, it changes nothing outside <prefix>,
# and it never needs root unless you ask for a prefix you cannot write.
#
# Options:
#   --prefix DIR     install there (default: $MSOA_PREFIX, else ~/.local)
#   --ref REF        branch or tag to install (default: main)
#   --system         use the Homebrew prefix when brew is installed, else
#                    /usr/local; refuses rather than using sudo
#   --no-model       do not download MSoA-0.5B; keep the bundled trained copy
#   --no-path        do not print PATH advice
#   --uninstall      remove an installation made here, and nothing else
#   --force          do not ask before uninstalling
#   -h, --help       this text
#
# Environment: MSOA_PREFIX, MSOA_REF, MSOA_REPO, MSOA_TARBALL (as install.sh).

set -o pipefail

MSOA_REPO="${MSOA_REPO:-ciao22king/MSoA}"
MSOA_REF="${MSOA_REF:-main}"
PREFIX="${MSOA_PREFIX:-}"
MODE=user
NO_MODEL=0
NO_PATH=0
UNINSTALL=0
FORCE=0

say() { printf '%s\n' "$*"; }
err() { printf 'msoa-setup: %s\n' "$*" >&2; }
die() { err "$*"; exit 1; }
need() { command -v "$1" >/dev/null 2>&1; }

usage() {
  cat <<'EOF'
MSoA setup

Usage:
  setup.sh [--prefix DIR] [--ref REF] [--system] [--no-model] [--no-path]
  setup.sh --uninstall [--prefix DIR] [--force]

  --prefix DIR     install there (default: $MSOA_PREFIX, else ~/.local)
  --ref REF        branch or tag to install (default: main)
  --system         use the Homebrew prefix when brew is installed, else
                   /usr/local; refuses rather than using sudo
  --no-model       do not download MSoA-0.5B; keep the bundled trained copy
  --no-path        do not print PATH advice
  --uninstall      remove an installation made here, and nothing else
  --force          do not ask before uninstalling
  -h, --help       this text
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) shift; PREFIX="${1:-}"; [ -n "$PREFIX" ] || die "--prefix needs a directory" ;;
    --prefix=*) PREFIX="${1#*=}"; [ -n "$PREFIX" ] || die "--prefix needs a directory" ;;
    --ref) shift; MSOA_REF="${1:-main}" ;;
    --ref=*) MSOA_REF="${1#*=}" ;;
    --system) MODE=system ;;
    --user) MODE=user ;;
    --no-model) NO_MODEL=1 ;;
    --no-path) NO_PATH=1 ;;
    --uninstall) UNINSTALL=1 ;;
    --force) FORCE=1 ;;
    -h | --help) usage; exit 0 ;;
    *) err "unknown argument: $1"; exit 64 ;;
  esac
  shift
done

# --- Where it goes ------------------------------------------------------------
if [ -z "$PREFIX" ]; then
  if [ "$MODE" = "system" ] && need brew; then
    PREFIX="$(brew --prefix 2>/dev/null || true)"
  fi
  if [ -z "$PREFIX" ] && [ "$MODE" = "system" ]; then
    PREFIX=/usr/local
  fi
  if [ -z "$PREFIX" ]; then
    PREFIX="$HOME/.local"
  fi
fi
# Strip every trailing slash, not just one: "//" with only the last slash
# removed stays "/", which passed the old emptiness check and let the
# uninstall path become /share/msoa (and /./share/msoa in the message).
while [ "$PREFIX" != "${PREFIX%/}" ]; do PREFIX="${PREFIX%/}"; done
# A root prefix turns lib/link into /share/msoa and /bin/msoa, and the empty
# prefix above meant the uninstall path could be ./share/msoa instead. Refuse
# both here, for install and uninstall alike.
[ -n "$PREFIX" ] || die "--prefix must not be the filesystem root"

lib="$PREFIX/share/msoa"
link="$PREFIX/bin/msoa"

# --- Uninstall ----------------------------------------------------------------
if [ "$UNINSTALL" = "1" ]; then
  if [ ! -e "$lib" ] && [ ! -e "$link" ] && [ ! -L "$link" ]; then
    say "Nothing installed under $PREFIX."
    exit 0
  fi
  if [ "$FORCE" != "1" ]; then
    if { : </dev/tty; } 2>/dev/null; then
      printf 'Remove %s and %s? [y/N] ' "$lib" "$link" >/dev/tty
      answer=""
      read -r answer </dev/tty 2>/dev/null || answer=""
      case "$answer" in
        y | Y | yes | YES | Yes) ;;
        *) say "Left as it is."; exit 1 ;;
      esac
    else
      die "refusing to uninstall without --force when stdin is not a terminal"
    fi
  fi
  [ -L "$link" ] && rm -f "$link"
  [ -e "$link" ] && rm -f "$link"
  [ -d "$lib" ] && rm -rf "$lib"
  say "Removed $lib and $link."
  say "Apps you already translated and MSoA-0.5B outside the prefix were left alone."
  exit 0
fi

# --- Say no early when the prefix cannot be written ---------------------------
parent="$PREFIX"
while [ ! -d "$parent" ] && [ "$parent" != "/" ] && [ "$parent" != "." ]; do
  parent=$(dirname "$parent")
done
[ -w "$parent" ] || die "$PREFIX is not writable by $(id -un); pick another --prefix (no sudo needed)"
if [ -d "$lib" ] && [ ! -w "$lib" ]; then
  die "$lib is not writable by $(id -un); run --uninstall there or pick another --prefix"
fi

# --- Find install.sh: this checkout, or the repository ------------------------
here=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]:-}" ]; then
  here=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
fi

work=""
cleanup() { [ -n "$work" ] && [ -d "$work" ] && rm -rf "$work"; }
trap cleanup EXIT INT TERM

installer=""
if [ -n "$here" ] && [ -f "$here/install.sh" ]; then
  installer="$here/install.sh"
else
  need curl || die "curl is required"
  work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-setup.XXXXXX") || die "cannot create a temporary directory"
  installer="$work/install.sh"
  say "Fetching install.sh from $MSOA_REPO ($MSOA_REF)"
  got=0
  for url in \
    "https://raw.githubusercontent.com/$MSOA_REPO/$MSOA_REF/install.sh" \
    "https://raw.githubusercontent.com/$MSOA_REPO/main/install.sh"; do
    if curl -fsSL --retry 3 --retry-delay 1 --connect-timeout 10 --max-time 120 \
      -A "msoa-setup/$MSOA_REPO" "$url" -o "$installer"; then
      got=1
      break
    fi
  done
  [ "$got" = "1" ] || die "could not download install.sh"
fi

# --- Install ------------------------------------------------------------------
export MSOA_REPO MSOA_REF MSOA_PREFIX="$PREFIX" MSOA_TRAIN=no
export MSOA_NO_MODEL="$NO_MODEL"
case ":$PATH:" in
  *":$PREFIX/bin:"*) ;;
  *) PATH="$PREFIX/bin:$PATH"; export PATH ;;
esac

say "MSoA setup — $PREFIX"
bash "$installer" --prefix "$PREFIX" --ref "$MSOA_REF" --no-train || die "install.sh failed"

[ -x "$link" ] || die "install.sh finished but $link is not there"

if [ "$NO_MODEL" = "1" ]; then
  say "MSoA-0.5B: using the trained copy that ships with MSoA"
fi

say ""
say "Installed $("$link" version 2>/dev/null | head -n 1)"
if [ "$NO_PATH" != "1" ]; then
  case ":$PATH:" in
    *":$PREFIX/bin:"*) ;;
    *) say "Add it to your PATH: export PATH=\"$PREFIX/bin:\$PATH\"" ;;
  esac
fi
