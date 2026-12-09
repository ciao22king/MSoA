#!/bin/bash
#
# MSoA installer.
#
#   curl -fsSL https://raw.githubusercontent.com/ciao22king/MSoA/main/install.sh | bash
#   ./install.sh --prefix "$HOME/.local"
#
# Installs the CLI into <prefix>/share/msoa and links <prefix>/bin/msoa.

set -o pipefail

MSOA_REPO="${MSOA_REPO:-ciao22king/MSoA}"
MSOA_REF="${MSOA_REF:-main}"
MSOA_PREFIX="${MSOA_PREFIX:-}"

say() { printf '%s\n' "$*"; }
err() { printf 'msoa-install: %s\n' "$*" >&2; }
die() { err "$*"; exit 1; }
need() { command -v "$1" >/dev/null 2>&1; }

usage() {
  cat <<'EOF'
MSoA installer

Usage:
  install.sh [--prefix DIR] [--ref REF]

Environment:
  MSOA_PREFIX  installation prefix (default: /usr/local when writable, else ~/.local)
  MSOA_REPO    GitHub repository (default: ciao22king/MSoA)
  MSOA_REF     branch or tag (default: main)
  MSOA_TARBALL local tarball to install instead of downloading
  MSOA_TRAIN   ask | yes | no  train MSoA-0.5B here after install (default: ask)
  MSOA_NO_MODEL 1 keeps the bundled MSoA-0.5B and downloads nothing

The download is retried three times with a timeout, so a slow network does not
leave a half-installed MSoA behind.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix)
      shift
      MSOA_PREFIX="${1:-}"
      [ -n "$MSOA_PREFIX" ] || die "--prefix needs a directory"
      ;;
    --prefix=*) MSOA_PREFIX="${1#*=}"; [ -n "$MSOA_PREFIX" ] || die "--prefix needs a directory" ;;
    --ref)
      shift
      MSOA_REF="${1:-main}"
      ;;
    --ref=*) MSOA_REF="${1#*=}" ;;
    --train) MSOA_TRAIN=yes ;;
    --no-train) MSOA_TRAIN=no ;;
    --no-model) MSOA_NO_MODEL=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      err "unknown argument: $1"
      usage >&2
      exit 64
      ;;
  esac
  shift
done

[ "$(uname -s)" = "Darwin" ] || die "MSoA runs on macOS only (this host is $(uname -s))"
need curl || die "curl is required"
need tar || die "tar is required"

# Where the source comes from: this checkout, a local tarball, or GitHub.
here=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]:-}" ]; then
  here=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
fi

work=""
cleanup() {
  if [ -n "$work" ] && [ -d "$work" ]; then
    rm -rf "$work"
  fi
}
trap cleanup EXIT INT TERM

src=""
if [ -n "$here" ] && [ -f "$here/bin/msoa" ]; then
  src="$here"
  say "Installing from this checkout: $src"
else
  work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-install.XXXXXX") || die "cannot create a temporary directory"
  if [ -n "${MSOA_TARBALL:-}" ]; then
    [ -f "$MSOA_TARBALL" ] || die "no such tarball: $MSOA_TARBALL"
    cp "$MSOA_TARBALL" "$work/source.tar.gz" || die "could not read $MSOA_TARBALL"
  else
    say "Downloading $MSOA_REPO ($MSOA_REF)"
    # MSOA_REF may be a branch or a release tag (--selfupdate passes a tag), so
    # try codeload first (both), then the tag archive, then the branch archive.
    got=0
    for url in \
      "https://codeload.github.com/$MSOA_REPO/tar.gz/$MSOA_REF" \
      "https://github.com/$MSOA_REPO/archive/refs/tags/$MSOA_REF.tar.gz" \
      "https://github.com/$MSOA_REPO/archive/refs/heads/$MSOA_REF.tar.gz"; do
      if curl -fsSL --retry 3 --retry-delay 1 --connect-timeout 10 --max-time 300 \
        -A "msoa-install/${MSOA_REPO}" "$url" -o "$work/source.tar.gz"; then
        got=1
        break
      fi
    done
    [ "$got" = "1" ] || die "download failed for $MSOA_REPO ($MSOA_REF)"
  fi
  tar -xzf "$work/source.tar.gz" -C "$work" || die "could not unpack the download"
  # A GitHub tarball unpacks to <work>/<Repo>-<ref>/bin/msoa, three levels down.
  src=$(find "$work" -maxdepth 3 -type f -path '*/bin/msoa' 2>/dev/null | head -n 1)
  [ -n "$src" ] || die "the download does not look like MSoA (bin/msoa is missing)"
  src=$(cd -P "$(dirname "$src")/.." && pwd)
fi

if [ -z "$MSOA_PREFIX" ]; then
  if [ -w /usr/local ] || [ -w /usr/local/bin ]; then
    MSOA_PREFIX=/usr/local
  else
    MSOA_PREFIX="$HOME/.local"
  fi
fi

# Refuse a root prefix: lib would be /share/msoa and the link /bin/msoa.
# Strip every trailing slash: "//" minus one slash is still "/".
while [ "$MSOA_PREFIX" != "${MSOA_PREFIX%/}" ]; do MSOA_PREFIX="${MSOA_PREFIX%/}"; done
[ -n "$MSOA_PREFIX" ] || die "--prefix must not be the filesystem root"

lib="$MSOA_PREFIX/share/msoa"
say "Installing to $lib"
mkdir -p "$MSOA_PREFIX/share" "$MSOA_PREFIX/bin" || die "cannot create $MSOA_PREFIX"

if [ -e "$lib" ]; then
  rm -rf "$lib" || die "cannot replace $lib"
fi

if need ditto; then
  ditto "$src" "$lib" || die "copy failed"
else
  cp -R "$src/." "$lib/" || die "copy failed"
fi
rm -rf "$lib/.git" 2>/dev/null || true
chmod +x "$lib/bin/msoa" || die "could not make $lib/bin/msoa executable"

# The release tag is the version. Record it so `msoa version` can report it;
# installing from a branch leaves no VERSION file and the CLI reports "dev".
case "$MSOA_REF" in
  v[0-9]* | [0-9]*) printf '%s\n' "$MSOA_REF" >"$lib/VERSION" 2>/dev/null || true ;;
  *) rm -f "$lib/VERSION" 2>/dev/null || true ;;
esac

if ! ln -sfn "$lib/bin/msoa" "$MSOA_PREFIX/bin/msoa"; then
  die "could not create $MSOA_PREFIX/bin/msoa"
fi

say ""
say "Installed:"
"$MSOA_PREFIX/bin/msoa" version || die "installation verification failed"

# MSoA-0.5B. A trained student ships with MSoA and works immediately; training
# it here re-measures compression on this Mac and refits it, which takes a few
# minutes and needs python3. Piped installs (`curl ... | bash`) have no terminal,
# so they are never left hanging on a prompt: they go straight to the trained
# weights, downloaded from Hugging Face, and fall back to the bundled copy.
msoa_ai_choice() {
  case "${MSOA_TRAIN:-ask}" in
    yes | no) printf '%s\n' "$MSOA_TRAIN" ;;
    *) printf 'ask\n' ;;
  esac
}

choice=$(msoa_ai_choice)
if [ "$choice" = "ask" ]; then
  if { : </dev/tty; } 2>/dev/null; then
    say ""
    say "MSoA-0.5B — the optimiser"
    say "  A trained model (785 parameters) ships with MSoA and works now."
    say "  Training it here re-measures compression on this Mac and refits it:"
    say "  a few minutes, and it needs python3."
    printf 'Train it on this Mac now? [y/N] ' >/dev/tty
    answer=""
    read -r answer </dev/tty 2>/dev/null || answer=""
    case "$answer" in
      y | Y | yes | YES | Yes) choice=yes ;;
      *) choice=no ;;
    esac
  else
    choice=no
  fi
fi

if [ "$choice" = "yes" ]; then
  say ""
  say "Training MSoA-0.5B on this Mac"
  if "$MSOA_PREFIX/bin/msoa" ai --train; then
    say "Model trained here; it now matches this machine."
  else
    err "training failed; using the pre-trained model instead"
    "$MSOA_PREFIX/bin/msoa" ai --pull || say "  (offline: keeping the bundled model)"
  fi
elif [ "${MSOA_NO_MODEL:-0}" = "1" ]; then
  # A package manager install has no business reaching the network: the trained
  # model that ships with MSoA is already there and `msoa ai --pull` can refresh
  # it whenever the user asks.
  say ""
  say "MSoA-0.5B: using the trained model that ships with MSoA"
else
  say ""
  say "MSoA-0.5B: downloading the trained model from Hugging Face"
  "$MSOA_PREFIX/bin/msoa" ai --pull || say "  (offline: keeping the bundled model)"
fi

case ":$PATH:" in
  *":$MSOA_PREFIX/bin:"*) ;;
  *)
    say ""
    say "Add MSoA to your PATH:"
    say "  echo 'export PATH=\"$MSOA_PREFIX/bin:\$PATH\"' >> ~/.zshrc"
    say "  source ~/.zshrc"
    ;;
esac

say ""
say "Next:"
say "  msoa doctor"
say "  msoa translate ~/Downloads/SomeApp.dmg"
