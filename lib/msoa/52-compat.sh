# shellcheck shell=bash
#
# MSoA — compatibility plan ("msoa compat").
#
# `msoa scan` answers "does this app run here?". `msoa compat` answers the next
# question: "what exactly would make it run, and in which order?". It walks the
# bundle once, classifies every dependency — present, inside the bundle,
# replaceable from a framework pack, or an absent system library the shim can
# stand in for — and prints the plan together with the command that carries it
# out.
#
# --json prints the same plan as schema-1 JSON and nothing else, so a wrapper, a
# support script or a bug report does not have to parse prose.

CP_FW=""     # name<TAB>library<TAB>minimum macOS<TAB>present|missing
CP_LIBS=""   # library<TAB>present|missing|bundle
CP_FW_MISSING=0
CP_LIBS_MISSING=0
CP_PLAN=""
CP_VERDICT=""
CP_COMMAND=""
CP_GATE_NEEDED=0

# msoa_compat_scan <app> — fill CP_FW and CP_LIBS. 1 = cannot analyse.
msoa_compat_scan() {
  local app="${1%/}" tmp macho dep fw fwmin state
  CP_FW=""
  CP_LIBS=""
  CP_FW_MISSING=0
  CP_LIBS_MISSING=0

  msoa_have otool || return 1
  tmp=$(msoa_tmpdir)
  msoa_macho_list "$app" >"$tmp/machos"
  [ -s "$tmp/machos" ] || return 1

  : >"$tmp/deps"
  while IFS= read -r macho; do
    msoa_macho_deps "$macho" >>"$tmp/deps"
  done <"$tmp/machos"
  sort -u "$tmp/deps" >"$tmp/uniq"

  : >"$tmp/fw"
  : >"$tmp/libs"
  while IFS= read -r dep; do
    [ -n "$dep" ] || continue
    case "$dep" in
      @*)
        case "$dep" in
          @rpath/* | @executable_path/* | @loader_path/*)
            printf '%s\tbundle\n' "$dep" >>"$tmp/libs"
            ;;
        esac
        continue
        ;;
    esac
    if fw=$(msoa_dep_framework_name "$dep"); then
      if [ -d "/System/Library/Frameworks/$fw.framework" ] ||
        [ -d "/System/Library/PrivateFrameworks/$fw.framework" ]; then
        state=present
      else
        state=missing
      fi
      fwmin=$(msoa_framework_min "$fw")
      printf '%s\t%s\t%s\t%s\n' "$fw" "$dep" "${fwmin:-?}" "$state" >>"$tmp/fw"
      continue
    fi
    msoa_is_system_dep "$dep" && continue
    if [ -e "$dep" ]; then
      printf '%s\tpresent\n' "$dep" >>"$tmp/libs"
    else
      printf '%s\tmissing\n' "$dep" >>"$tmp/libs"
    fi
  done <"$tmp/uniq"

  # Several private paths can name the same framework: one line per name.
  sort -u -t "$(printf '\t')" -k1,1 "$tmp/fw" >"$tmp/fw.uniq" 2>/dev/null ||
    cp "$tmp/fw" "$tmp/fw.uniq"
  CP_FW=$(cat "$tmp/fw.uniq")
  CP_LIBS=$(sort -u "$tmp/libs")

  CP_FW_MISSING=$(printf '%s\n' "$CP_FW" | awk -F'\t' '$4 == "missing"' | wc -l | tr -d ' ')
  CP_LIBS_MISSING=$(printf '%s\n' "$CP_LIBS" | awk -F'\t' '$2 == "missing"' | wc -l | tr -d ' ')
  return 0
}

# msoa_compat_decide <input> — set CP_VERDICT, CP_PLAN, CP_COMMAND, CP_GATE_NEEDED.
msoa_compat_decide() {
  local input="$1" host step
  host=$(msoa_os_version)
  CP_PLAN=""
  CP_GATE_NEEDED=0
  CP_COMMAND=""

  if [ "$AN_ARCH_OK" != "1" ]; then
    CP_VERDICT="blocked"
    return 0
  fi
  if [ "$CP_LIBS_MISSING" -gt 0 ]; then
    CP_VERDICT="needs-packs"
    CP_COMMAND="msoa translate $(msoa_shell_quote "$input") --frameworks DIR"
    return 0
  fi

  if [ -n "$AN_REQUIRED" ] && ! msoa_version_ge "$host" "$AN_REQUIRED"; then
    CP_GATE_NEEDED=1
    CP_PLAN="translate"
  fi
  if [ "$CP_FW_MISSING" -gt 0 ]; then
    step=shim
    case " $CP_PLAN " in
      *" shim "*) ;;
      *) CP_PLAN="${CP_PLAN:+$CP_PLAN }shim" ;;
    esac
    CP_VERDICT="translatable-with-shim"
  elif [ "$CP_GATE_NEEDED" = "1" ]; then
    CP_VERDICT="translatable"
  else
    CP_VERDICT="ready"
  fi

  case "$CP_VERDICT" in
    translatable) CP_COMMAND="msoa translate $(msoa_shell_quote "$input")" ;;
    translatable-with-shim)
      CP_COMMAND="msoa translate $(msoa_shell_quote "$input") --shim"
      ;;
  esac
}

msoa_compat_print() {
  local host name lib minv state reason
  host=$(msoa_os_version)

  msoa_step "plan"
  if [ "$AN_ARCH_OK" = "1" ]; then
    msoa_ok "architecture: ${AN_ARCHS:-$(msoa_host_arch)} runs on $(msoa_host_arch)"
    [ -n "$AN_ARCH_REASON" ] && msoa_note "$AN_ARCH_REASON"
  else
    msoa_warn "$AN_ARCH_REASON"
  fi

  if [ "$CP_GATE_NEEDED" = "1" ]; then
    msoa_warn "launch gate: the app asks for macOS $AN_REQUIRED, this Mac has $host"
    msoa_note "translation lowers LSMinimumSystemVersion and the Mach-O minos to $host"
  else
    msoa_ok "launch gate: nothing to lower (app asks for macOS ${AN_REQUIRED:-any})"
  fi

  if [ -n "$CP_FW" ]; then
    while IFS=$'\t' read -r name lib minv state; do
      [ -n "$name" ] || continue
      if [ "$state" = "present" ]; then
        msoa_ok "$name.framework (macOS >= $minv) — installed"
      else
        msoa_warn "$name.framework (macOS >= $minv) — not on this Mac, the shim can stand in"
        msoa_note "NULL stubs: whatever uses $name will not work, the rest will"
      fi
    done <<EOF
$CP_FW
EOF
  fi

  if [ -n "$CP_LIBS" ]; then
    while IFS=$'\t' read -r lib state; do
      [ -n "$lib" ] || continue
      case "$state" in
        bundle) msoa_ok "$lib — inside the bundle" ;;
        present) msoa_ok "$lib — installed" ;;
        missing) msoa_warn "$lib — MISSING, this one needs a framework pack" ;;
      esac
    done <<EOF
$CP_LIBS
EOF
  fi

  msoa_step "verdict"
  msoa_field "state" "$CP_VERDICT"
  case "$CP_VERDICT" in
    ready)
      msoa_say "  Nothing to do: the app can open as it is."
      ;;
    translatable)
      msoa_say "  Only the version gate stands in the way."
      ;;
    translatable-with-shim)
      msoa_say "  The gate is patchable, but system libraries this macOS never had"
      msoa_say "  are missing. The shim makes the app start anyway."
      ;;
    needs-packs)
      msoa_say "  Third-party libraries are missing from the bundle. Put compatible"
      msoa_say "  builds in ~/.msoa/frameworks (or pass --frameworks DIR) first."
      ;;
    blocked)
      msoa_say "  No slice for $(msoa_host_arch): translation and shim cannot fix that."
      ;;
  esac
  if [ -n "$CP_COMMAND" ]; then
    msoa_say ""
    msoa_say "  next: $CP_COMMAND"
  fi
  return 0
}

# Schema 1. One object per framework and library, plus the verdict, plus the
# catalogue profile of the app ("profile"), null when the app is not listed.
msoa_compat_json() {
  local name lib minv state sep p_class p_blockers p_strategy p_note
  IFS='|' read -r p_class p_blockers p_strategy p_note <<EOF
$(msoa_profile_fields "$AN_ID")
EOF
  printf '{\n'
  printf '  "schema": 1,\n'
  printf '  "generator": "msoa %s",\n' "$(msoa_json_escape "$MSOAg_VERSION")"
  printf '  "app": "%s",\n' "$(msoa_json_escape "$AN_APP")"
  printf '  "name": "%s",\n' "$(msoa_json_escape "$AN_NAME")"
  printf '  "bundleId": "%s",\n' "$(msoa_json_escape "$AN_ID")"
  if [ -z "$p_class$p_blockers$p_strategy$p_note" ]; then
    printf '  "profile": null,\n'
  else
    printf '  "profile": {"class": "%s", "blockers": "%s", "strategy": "%s", "note": "%s"},\n' \
      "$(msoa_json_escape "$p_class")" "$(msoa_json_escape "$p_blockers")" \
      "$(msoa_json_escape "$p_strategy")" "$(msoa_json_escape "$p_note")"
  fi
  printf '  "frameworks": %s,\n' "$(msoa_frameworks_json "$AN_APP")"
  printf '  "version": "%s",\n' "$(msoa_json_escape "$AN_VERSION")"
  printf '  "host": {"os": "%s", "arch": "%s"},\n' \
    "$(msoa_json_escape "$(msoa_os_version)")" "$(msoa_json_escape "$(msoa_host_arch)")"
  printf '  "requires": "%s",\n' "$(msoa_json_escape "$AN_REQUIRED")"
  printf '  "architectures": "%s",\n' "$(msoa_json_escape "$AN_ARCHS")"
  printf '  "architecture": {"ok": %s, "reason": "%s"},\n' \
    "$([ "$AN_ARCH_OK" = "1" ] && printf true || printf false)" \
    "$(msoa_json_escape "$AN_ARCH_REASON")"
  printf '  "gate": {"needsPatch": %s, "required": "%s", "host": "%s"},\n' \
    "$([ "$CP_GATE_NEEDED" = "1" ] && printf true || printf false)" \
    "$(msoa_json_escape "$AN_REQUIRED")" "$(msoa_json_escape "$(msoa_os_version)")"

  printf '  "dependencyFrameworks": ['
  sep=""
  while IFS=$'\t' read -r name lib minv state; do
    [ -n "$name" ] || continue
    if [ -n "$sep" ]; then printf ','; fi
    sep=1
    printf '\n    {"name": "%s", "library": "%s", "minimum": "%s", "present": %s, "shim": %s}' \
      "$(msoa_json_escape "$name")" "$(msoa_json_escape "$lib")" \
      "$(msoa_json_escape "$minv")" \
      "$([ "$state" = "present" ] && printf true || printf false)" \
      "$([ "$state" = "present" ] && printf false || printf true)"
  done <<EOF
$CP_FW
EOF
  [ -n "$sep" ] && printf '\n  '
  printf '],\n'

  printf '  "libraries": ['
  sep=""
  while IFS=$'\t' read -r lib state; do
    [ -n "$lib" ] || continue
    if [ -n "$sep" ]; then printf ','; fi
    sep=1
    printf '\n    {"path": "%s", "state": "%s"}' \
      "$(msoa_json_escape "$lib")" "$(msoa_json_escape "$state")"
  done <<EOF
$CP_LIBS
EOF
  [ -n "$sep" ] && printf '\n  '
  printf '],\n'

  printf '  "verdict": "%s",\n' "$(msoa_json_escape "$CP_VERDICT")"
  printf '  "plan": ['
  sep=""
  case "$CP_PLAN" in
    *translate*)
      printf '"translate"'
      sep=1
      ;;
  esac
  case "$CP_PLAN" in
    *shim*)
      if [ -n "$sep" ]; then printf ', '; fi
      printf '"shim"'
      sep=1
      ;;
  esac
  case "$CP_VERDICT" in
    needs-packs)
      if [ -n "$sep" ]; then printf ', '; fi
      printf '"frameworks"'
      sep=1
      ;;
  esac
  printf '],\n'
  printf '  "command": "%s"\n' "$(msoa_json_escape "$CP_COMMAND")"
  printf '}\n'
}

msoa_cmd_compat() {
  local input="" json=0 p_fields p_class p_blockers p_strategy p_note
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) msoa_die "unknown option: $1 (see: msoa help compat)" ;;
      *)
        [ -z "$input" ] || msoa_die "compat takes one input at a time"
        input="$1"
        ;;
    esac
    shift
  done
  [ -n "$input" ] || msoa_die "usage: msoa compat <app|dmg|zip|pkg> [--json]"
  msoa_require_macos
  msoa_stage_input "$input" || exit 1
  msoa_analyze "$MSOAg_STAGE_APP"
  if [ "$AN_ANALYZED" != "1" ]; then
    msoa_die "not a readable app bundle: $input"
  fi
  msoa_compat_scan "$AN_APP"
  msoa_compat_decide "$input"

  if [ "$json" = "1" ]; then
    msoa_compat_json
    return 0
  fi

  msoa_heading "MSoA compat"
  msoa_field "host" "$(msoa_describe_host)"
  msoa_field "app" "$AN_APP"
  msoa_field "name" "$AN_NAME"
  [ -n "$AN_ID" ] && msoa_field "bundle id" "$AN_ID"
  [ -n "$AN_VERSION" ] && msoa_field "version" "$AN_VERSION"
  # Catalogue profile, same fields as the JSON block.
  p_fields=$(msoa_profile_fields "$AN_ID")
  IFS='|' read -r p_class p_blockers p_strategy p_note <<EOF
$p_fields
EOF
  if [ -n "$p_class" ]; then
    msoa_field "profile" "$p_class"
    [ -n "$p_blockers" ] && msoa_field "blockers" "$p_blockers"
    [ -n "$p_strategy" ] && msoa_field "strategy" "$p_strategy"
  else
    msoa_field "profile" "none"
  fi
  _fw_csv=$(msoa_frameworks_csv "$AN_APP")
  if [ -n "$_fw_csv" ]; then
    msoa_field "frameworks" "$_fw_csv"
  else
    msoa_field "frameworks" "none"
  fi
  msoa_compat_print
  return 0
}


msoa_cmd_frameworks_app() {
  local app="" json=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) msoa_err "unknown option: $1 (see: msoa help frameworks)"; return 1 ;;
      *)
        [ -z "$app" ] || { msoa_err "frameworks takes one app at a time"; return 1; }
        app="$1"
        ;;
    esac
    shift
  done
  if [ -z "$app" ]; then
    msoa_err "usage: msoa frameworks <app> [--json]"
    return 2
  fi
  if [ ! -d "$app" ]; then
    msoa_err "not a readable app bundle: $app"
    return 1
  fi
  app="${app%/}"
  local bid class blockers strategy note p_fields
  bid=$(msoa_plist_get "$(msoa_app_plist "$app")" CFBundleIdentifier)
  p_fields=$(msoa_profile_fields "$bid")
  IFS='|' read -r class blockers strategy note <<INNER
$p_fields
INNER
  [ -n "$class" ] || class=""
  [ -n "$blockers" ] || blockers=""
  local frameworks
  frameworks=$(msoa_detect_frameworks "$app" 2>/dev/null)

  if [ "$json" = "1" ]; then
    local out="" sep="" token path
    while IFS=$'	' read -r token path; do
      [ -n "$token" ] || continue
      if [ -n "$sep" ]; then out="$out,"; fi
      sep=1
      out="$out{\"token\": \"$(msoa_json_escape "$token")\", \"path\": \"$(msoa_json_escape "$path")\"}"
    done <<INNER
$frameworks
INNER
    printf '{\"app\": \"%s\", \"bundleId\": \"%s\", \"profile\": %s, \"blockers\": \"%s\", \"frameworks\": [%s]}\n' \
      "$(msoa_json_escape "${app##*/}")" \
      "$(msoa_json_escape "$bid")" \
      "$([ -n "$class" ] && printf '{\"class\": \"%s\", \"blockers\": \"%s\"}' "$(msoa_json_escape "$class")" "$(msoa_json_escape "$blockers")" || printf 'null')" \
      "$(msoa_json_escape "$blockers")" \
      "$out"
    return 0
  fi

  msoa_heading "MSoA frameworks"
  msoa_field "app" "${app##*/}"
  [ -n "$bid" ] && msoa_field "bundle id" "$bid"
  if [ -n "$class" ]; then
    msoa_field "profile" "$class"
    [ -n "$blockers" ] && msoa_field "blockers" "$blockers"
  else
    msoa_field "profile" "none"
    msoa_field "blockers" "none"
  fi
  if [ -z "$frameworks" ]; then
    msoa_note "no bundled frameworks detected"
  else
    while IFS=$'	' read -r token path; do
      [ -n "$token" ] || continue
      msoa_field "framework" "$token $path"
    done <<INNER
$frameworks
INNER
  fi
  return 0
}

msoa_cmd_frameworks() {
  local first="" arg
  for arg in "$@"; do
    case "$arg" in -*) continue ;; esac
    first="$arg"; break
  done
  if [ -z "$first" ]; then
    msoa_cmd_framework_packs "$@"
  elif [ -d "$first/Contents" ]; then
    msoa_cmd_frameworks_app "$@"
  else
    msoa_cmd_framework_packs "$@"
  fi
}
