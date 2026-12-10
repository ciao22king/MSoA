#!/bin/bash
# data/translate-profiles.tsv must keep its exact header, at least 55 app
# rows, no empty field, a class from the allowed list, and every blocker
# value from the allowed list.
#   ./tests/translate-profiles.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
tsv="$root/data/translate-profiles.tsv"
tab=$(printf '\t')
fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }

[ -f "$tsv" ] || { printf 'FAIL  missing %s\n' "$tsv"; exit 1; }

header=$(head -n 1 "$tsv")
want_header="bundle_id${tab}name${tab}class${tab}blockers${tab}strategy${tab}note"
if [ "$header" != "$want_header" ]; then
  bad "header is [$header], want [$want_header]"
fi

lines=$(wc -l <"$tsv" | tr -d ' ')
rows=$((lines - 1))
if [ "$rows" -lt 55 ]; then
  bad "only $rows app rows, need at least 55"
fi

allowed_classes=" electron catalyst native-appkit native-swiftui adobe office game-launcher driver-or-kext developer media-pro utility "
allowed_blockers=" hardened-runtime library-validation nested-xpc nested-helper-app app-extension swift-runtime swiftui-weak-link arm64-only x86-only metal-required gamecenter-sip kext-required vm-framework sparkle-updater notarized-strict code-resources-hash jit cef-bundle qt-framework gtk-framework java-runtime dotnet-runtime unity-engine unreal-engine rosetta-required electron tauri flutter python-embedded adobe-cep moltenvk webkit-embedded "

lineno=1
while IFS="$tab" read -r bundle_id name class blockers strategy note extra; do
  lineno=$((lineno + 1))
  if [ "$lineno" = "2" ] && [ "$bundle_id" = "bundle_id" ]; then
    continue
  fi
  case "$bundle_id" in
    '' | \#*) continue ;;
  esac
  if [ -n "$extra" ]; then
    bad "line $lineno: more than 6 fields"
  fi
  for field in "$bundle_id" "$name" "$class" "$blockers" "$strategy" "$note"; do
    if [ -z "$field" ]; then
      bad "line $lineno ($bundle_id): empty field"
    fi
  done
  case "$allowed_classes" in
    *" $class "*) ;;
    *) bad "line $lineno ($bundle_id): class [$class] not allowed" ;;
  esac
  old_ifs="$IFS"
  IFS=","
  # shellcheck disable=SC2086
  set -- $blockers
  IFS="$old_ifs"
  for b in "$@"; do
    case "$b" in
      *[!a-z0-9-]* | '') bad "line $lineno ($bundle_id): malformed blocker [$b]" ;;
    esac
    case "$allowed_blockers" in
      *" $b "*) ;;
      *) bad "line $lineno ($bundle_id): blocker [$b] not allowed" ;;
    esac
  done
done <"$tsv"

if [ "$fail" = "0" ]; then
  printf 'PASS  translate-profiles: %s app rows, header and values clean\n' "$rows"
  printf 'translate-profiles: clean\n'
  exit 0
fi
exit 1
