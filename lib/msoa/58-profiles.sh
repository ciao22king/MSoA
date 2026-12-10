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
  row=$(awk -F'\t' -v id="$1" 'NR>1 && $1 != "" && $1 !~ /^#/ && $1==id { print; exit }' "$file")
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
  for framework in cef-bundle qt-framework gtk-framework java-runtime dotnet-runtime unity-engine unreal-engine rosetta-required; do
    case ",$blockers," in
      *",$framework,"*)
        msoa_note "framework: $framework"
        ;;
    esac
  done
  return 0
}
