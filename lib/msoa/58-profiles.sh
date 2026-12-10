# shellcheck shell=bash
#
# MSoA — the catalogue of hard-to-translate apps (data/translate-profiles.tsv).
#
# translate reads the row for this app, says what will be forced, and
# refuses early when a blocker cannot be fixed by re-signing (a kext, a VM
# framework, an arm64-only build, a Metal feature, Game Center under SIP).

msoa_profile_path() {
  printf '%s\n' "${MSOAg_DATA:-$MSOAg_ROOT/data}/translate-profiles.tsv"
}

# msoa_profile_row <bundle-id> — print the catalogue row for an id, or return 1.
msoa_profile_row() { # <bundle-id>
  local file row
  file=$(msoa_profile_path)
  [ -f "$file" ] || return 1
  [ -n "$1" ] || return 1
  row=$(awk -F'\t' -v id="$1" 'NR>1 && NF>=6 && $1 != "" && $1 !~ /^#/ && $1==id { print; exit }' "$file")
  [ -n "$row" ] || return 1
  printf '%s\n' "$row"
}

# msoa_profile_lookup <app> — print the catalogue row for <app>, or return 1.
msoa_profile_lookup() { # <app>
  local app="${1%/}" id
  id=$(msoa_plist_get "$(msoa_app_plist "$app")" CFBundleIdentifier) || return 1
  [ -n "$id" ] || return 1
  msoa_profile_row "$id"
}

# msoa_profile_fields <bundle-id> — one tab line: class, blockers, strategy,
# note. An id that is not in the catalogue prints four empty fields (three
# tabs) and still returns 0, so JSON and text output can use it without a
# branch.
msoa_profile_fields() { # <bundle-id>
  local row class blockers strategy note
  row=$(msoa_profile_row "$1") || row=""
  if [ -z "$row" ]; then
    printf '|||\n'
    return 0
  fi
  # shellcheck disable=SC2034 # fields 1 and 2 are not needed here
  IFS='|' read -r _id _name class blockers strategy note <<EOF
$(printf '%s' "$row" | tr '\t' '|')
EOF
  printf '%s|%s|%s|%s\n' "$class" "$blockers" "$strategy" "$note"
  return 0
}

# msoa_profile_summary <app> — say what translate will force on this app.
msoa_profile_summary() { # <app>
  local app="${1%/}" row class blockers strategy blocker
  row=$(msoa_profile_lookup "$app") || row=""
  if [ -z "$row" ]; then
    msoa_note "profile: none (this app is not in data/translate-profiles.tsv)"
    return 0
  fi
  # shellcheck disable=SC2034 # fields 1, 2 and 6 are not needed here
  IFS='|' read -r _id _name class blockers strategy _note <<EOF
$(printf '%s' "$row" | tr '\t' '|')
EOF
  msoa_note "profile: $class"
  msoa_note "blockers: $blockers"
  msoa_note "$strategy"
  for blocker in kext-required vm-framework arm64-only metal-required gamecenter-sip; do
    case ",$blockers," in
      *",$blocker,"*)
        msoa_warn "this app needs $blocker: translation cannot make it run on this macOS"
        ;;
    esac
  done
  for framework in cef-bundle qt-framework gtk-framework java-runtime dotnet-runtime unity-engine unreal-engine rosetta-required electron tauri flutter python-embedded adobe-cep moltenvk webkit-embedded; do
    case ",$blockers," in
      *",$framework,"*)
        msoa_note "framework: $framework"
        ;;
    esac
  done
  msoa_frameworks_report "$app"
  return 0
}

# msoa_detect_frameworks <app> — print one "token<TAB>path" line per framework
# found inside <app>/Contents. Returns 1 when <app> is not a directory.
msoa_detect_frameworks() { # <app>
  local app="${1%/}"
  [ -d "$app" ] || return 1
  local root="$app/Contents"
  [ -d "$root" ] || root="$app"
  {
    find "$root" -maxdepth 6 -type f -path '*Chromium Embedded Framework*' 2>/dev/null | while IFS= read -r p; do printf 'cef-bundle\t%s\n' "$p"; done
    find "$root" -maxdepth 6 \( -type f -o -type d \) \( -name 'QtCore*' -o -name 'libQt*' \) 2>/dev/null | while IFS= read -r p; do printf 'qt-framework\t%s\n' "$p"; done
    find "$root" -maxdepth 6 -type f -name 'libgtk-*' 2>/dev/null | while IFS= read -r p; do printf 'gtk-framework\t%s\n' "$p"; done
    find "$root" -maxdepth 6 -type f -name 'libjvm.dylib' 2>/dev/null | while IFS= read -r p; do printf 'java-runtime\t%s\n' "$p"; done
    find "$root" -maxdepth 6 \( -type d -name 'MonoBundle' -o -type f -name 'libmonosgen*' \) 2>/dev/null | while IFS= read -r p; do printf 'dotnet-runtime\t%s\n' "$p"; done
    find "$root" -maxdepth 6 \( -type f -name 'UnityPlayer.dylib' -o -type d -name 'UnityFramework' \) 2>/dev/null | while IFS= read -r p; do printf 'unity-engine\t%s\n' "$p"; done
    find "$root" -maxdepth 6 \( -type f -name 'UE4Game*' -o -path '*UnrealEngine*' \) 2>/dev/null | while IFS= read -r p; do printf 'unreal-engine\t%s\n' "$p"; done
    find "$root" -maxdepth 6 -path '*Electron Framework*' 2>/dev/null | while IFS= read -r p; do printf 'electron\t%s\n' "$p"; done
    find "$root" -maxdepth 6 \( -type f -name 'libwebkit2gtk*' -o -path '*Tauri*' \) 2>/dev/null | while IFS= read -r p; do printf 'tauri\t%s\n' "$p"; done
    find "$root" -maxdepth 6 \( -type d -name 'FlutterMacOS*' -o -type f -name 'FlutterMacOS*' -o -path '*App.framework/App*' \) 2>/dev/null | while IFS= read -r p; do printf 'flutter\t%s\n' "$p"; done
    find "$root" -maxdepth 6 \( -path '*Python.framework*' -o -name 'libpython3*' \) 2>/dev/null | while IFS= read -r p; do printf 'python-embedded\t%s\n' "$p"; done
    find "$root" -maxdepth 6 \( -path '*CEP*' -o -path '*CSXS*' \) 2>/dev/null | while IFS= read -r p; do printf 'adobe-cep\t%s\n' "$p"; done
    find "$root" -maxdepth 6 -path '*MoltenVK*' 2>/dev/null | while IFS= read -r p; do printf 'moltenvk\t%s\n' "$p"; done
    find "$root" -maxdepth 6 -path '*WebKit.framework*' -path '*Contents/Frameworks*' 2>/dev/null | while IFS= read -r p; do printf 'webkit-embedded\t%s\n' "$p"; done
  } | sort -u -k1,1
  return 0
}

# msoa_frameworks_report <app> — note each framework found inside <app>.
msoa_frameworks_report() { # <app>
  local app="${1%/}" line token path found=0
  while IFS="$(printf '\t')" read -r token path; do
    [ -n "$token" ] || continue
    msoa_note "framework found: $token ($path)"
    found=1
  done < <(msoa_detect_frameworks "$app" 2>/dev/null)
  if [ "$found" = "0" ]; then
    msoa_note "frameworks: none detected"
  fi
  return 0
}

# msoa_frameworks_csv <app> — comma-separated tokens (no spaces), or empty line.
msoa_frameworks_csv() { # <app>
  local app="${1%/}"
  [ -d "$app" ] || { printf '\n'; return 0; }
  msoa_detect_frameworks "$app" 2>/dev/null | cut -f1 | sort -u | paste -sd, -
  return 0
}

# msoa_frameworks_json <app> — JSON array of tokens, escaped.
msoa_frameworks_json() { # <app>
  local app="${1%/}" t first=1
  if [ ! -d "$app" ]; then
    printf '[]'
    return 0
  fi
  printf '['
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    if [ "$first" = "1" ]; then
      first=0
    else
      printf ','
    fi
    printf '"%s"' "$(msoa_json_escape "$t")"
  done < <(msoa_detect_frameworks "$app" 2>/dev/null | cut -f1 | sort -u)
  printf ']'
  return 0
}

# msoa_cmd_apps [--json] [--query <text>] — list the catalogue.
msoa_cmd_apps() { # [--json] [--query <text>]
  local json=0 query=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) json=1; shift ;;
      --query)
        if [ $# -lt 2 ]; then
          msoa_err "msoa apps: --query requires a value"
          return 2
        fi
        query="$2"; shift 2 ;;
      --help|-h|help)
        msoa_say "usage: msoa apps [--json] [--query <text>]"
        return 0 ;;
      *)
        msoa_err "msoa apps: unknown option: $1"
        return 2 ;;
    esac
  done

  local file
  file=$(msoa_profile_path)
  [ -f "$file" ] || { msoa_err "msoa apps: catalogue not found: $file"; return 1; }

  local n=0 first=1
  local lq=""
  if [ -n "$query" ]; then
    lq=$(printf '%s' "$query" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')
  fi

  local _hdr="" _skip=0
  IFS= read -r _hdr < "$file" || true
  case "$_hdr" in bundle_id*) _skip=1 ;; esac

  if [ "$json" = "1" ]; then
    printf '['
    while IFS=$'\t' read -r bid name class blockers strategy note; do
      [ -n "$bid" ] || continue
      case "$bid" in \#*) continue ;; esac
      if [ -n "$lq" ]; then
        local ln li
        ln=$(printf '%s' "$name" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')
        li=$(printf '%s' "$bid" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')
        case "$ln$li" in *"$lq"*) ;; *) continue ;; esac
      fi
      if [ "$first" = "1" ]; then first=0; else printf ','; fi
      # blockers array
      printf '{"bundleId":"%s","name":"%s","class":"%s","blockers":[' \
        "$(msoa_json_escape "$bid")" "$(msoa_json_escape "$name")" "$(msoa_json_escape "$class")"
      local b firstb=1 t
      if [ -n "$blockers" ]; then
        local IFS=','
        for t in $blockers; do
          [ -n "$t" ] || continue
          if [ "$firstb" = "1" ]; then firstb=0; else printf ','; fi
          printf '"%s"' "$(msoa_json_escape "$t")"
        done
      fi
      printf '],"strategy":"%s","note":"%s"}' "$(msoa_json_escape "$strategy")" "$(msoa_json_escape "$note")"
      n=$((n + 1))
    done < <(if [ "$_skip" = "1" ]; then tail -n +2 "$file"; else cat "$file"; fi)
    printf ']\n'
  else
    while IFS=$'\t' read -r bid name class blockers strategy note; do
      [ -n "$bid" ] || continue
      case "$bid" in \#*) continue ;; esac
      if [ -n "$lq" ]; then
        local ln li
        ln=$(printf '%s' "$name" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')
        li=$(printf '%s' "$bid" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')
        case "$ln$li" in *"$lq"*) ;; *) continue ;; esac
      fi
      local bdisp="$blockers"
      [ -n "$bdisp" ] || bdisp="-"
      printf '%s\t%s\t%s\t%s\t%s\n' "$bid" "$name" "$class" "$bdisp" "$strategy"
      n=$((n + 1))
    done < <(if [ "$_skip" = "1" ]; then tail -n +2 "$file"; else cat "$file"; fi)
  fi

  printf 'apps: %d\n' "$n" >&2
  return 0
}
