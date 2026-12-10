# shellcheck shell=bash
#
# MSoA — third-party translation steps.
#
# A plugin is a line in a configuration file, not a change to MSoA's scripts:
#
#   name<TAB>stage<TAB>command
#
# The file is ~/.msoa/plugins.tsv (or $MSOAg_PLUGIN_FILE), and `#` starts a
# comment. One stage exists today:
#
#   post-translate   runs on the translated bundle just before MSoA re-signs
#                    it, so a plugin can change the payload and the signature
#                    MSoA applies still covers the result
#
# The command runs through `sh -c` with the working directory set to the
# bundle's parent, and these variables in the environment:
#
#   MSOA_PLUGIN_NAME    the name from the first column
#   MSOA_PLUGIN_STAGE   post-translate
#   MSOA_PLUGIN_APP     the translated bundle (a directory)
#   MSOA_PLUGIN_INPUT   the input the user gave
#   MSOA_PLUGIN_ROOT    MSoA's own directory, for a plugin that wants its data
#
# A plugin that fails, or runs longer than $MSOAg_PLUGIN_TIMEOUT seconds (60 by
# default), is reported and does not abort the translation: MSoA's own work is
# already done at that point, and a third-party step that breaks must not take
# the app down with it.

msoa_plugins_file() {
  printf '%s' "${MSOAg_PLUGIN_FILE:-${MSOA_PLUGIN_FILE:-$HOME/.msoa/plugins.tsv}}"
}

# msoa_plugins_field <file> <stage> — one "name<TAB>command" line per plugin.
# The parser is the same one the runner uses, so `plugins list` can never show
# a plugin that would not run.
msoa_plugins_field() {
  local file="$1" stage="$2" name st cmd tab
  tab=$(printf '\t')
  [ -f "$file" ] || return 0
  while IFS="$tab" read -r name st cmd; do
    case "$name" in
      '' | '#'*) continue ;;
    esac
    [ "$st" = "$stage" ] || continue
    printf '%s\t%s\n' "$name" "$cmd"
  done <"$file"
  return 0
}

# msoa_plugins_run_one <name> <stage> <command> <app> <input>
# 0 when the plugin succeeded, its exit status otherwise, 124 on timeout.
msoa_plugins_run_one() {
  local name="$1" stage="$2" command="$3" app="$4" input="$5"
  local timeout pid waited dir rc
  timeout="${MSOAg_PLUGIN_TIMEOUT:-${MSOA_PLUGIN_TIMEOUT:-60}}"
  case "$timeout" in
    '' | *[!0-9]*) timeout=60 ;;
  esac
  dir=$(dirname "$app")
  (
    cd "$dir" 2>/dev/null || exit 1
    MSOA_PLUGIN_NAME="$name"
    MSOA_PLUGIN_STAGE="$stage"
    MSOA_PLUGIN_APP="$app"
    MSOA_PLUGIN_INPUT="$input"
    MSOA_PLUGIN_ROOT="$MSOAg_ROOT"
    export MSOA_PLUGIN_NAME MSOA_PLUGIN_STAGE MSOA_PLUGIN_APP MSOA_PLUGIN_INPUT MSOA_PLUGIN_ROOT
    sh -c "$command"
  ) &
  pid=$!
  waited=0
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$waited" -ge "$timeout" ]; then
      kill -TERM "$pid" 2>/dev/null || true
      sleep 1
      kill -KILL "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      return 124
    fi
    sleep 1
    waited=$((waited + 1))
  done
  wait "$pid"
  rc=$?
  return "$rc"
}

# msoa_plugins_run <stage> <app> <input> — every plugin for that stage, in the
# order the file lists them. Never exits non-zero itself: a broken plugin is a
# warning on a translation that has already succeeded.
msoa_plugins_run() {
  local stage="$1" app="$2" input="$3" file name cmd tab count rc seen
  file=$(msoa_plugins_file)
  [ -f "$file" ] && [ -r "$file" ] || return 0
  tab=$(printf '\t')
  count=0
  seen=" "
  while IFS="$tab" read -r name cmd; do
    [ -n "$name" ] || continue
    case "$seen" in
      *" $name "*) continue ;;
    esac
    seen="$seen$name "
    count=$((count + 1))
    msoa_note "plugin $name ($stage)"
    msoa_plugins_run_one "$name" "$stage" "$cmd" "$app" "$input"
    rc=$?
    case "$rc" in
      0) msoa_ok "plugin $name finished" ;;
      124) msoa_warn "plugin $name timed out after ${MSOAg_PLUGIN_TIMEOUT:-${MSOA_PLUGIN_TIMEOUT:-60}}s; the translation still stands" ;;
      *) msoa_warn "plugin $name failed (exit $rc); the translation still stands" ;;
    esac
  done <<EOF
$(msoa_plugins_field "$file" "$stage")
EOF
  [ "$count" -gt 0 ] || return 0
  return 0
}

# msoa_plugins_check <file> — 0 when every line parses, printing each problem.
msoa_plugins_check() {
  local file="$1" name stage cmd tab line n problems seen
  tab=$(printf '\t')
  problems=0
  n=0
  seen=" "
  [ -f "$file" ] || {
    printf '%s\n' "$file: no such file"
    return 1
  }
  while IFS= read -r line; do
    n=$((n + 1))
    case "$line" in
      '' | '#'*) continue ;;
    esac
    # three columns, exactly
    case "$line" in
      *"$tab"*"$tab"*) ;;
      *)
        printf '%s:%s: expected name, stage and command separated by TABs\n' "$file" "$n"
        problems=$((problems + 1))
        continue
        ;;
    esac
    name=${line%%"$tab"*}
    stage=${line#*"$tab"}
    stage=${stage%%"$tab"*}
    cmd=${line##*"$tab"}
    case "$seen" in
      *" $name "*) printf '%s:%s: %s is listed twice\n' "$file" "$n" "$name" && problems=$((problems + 1)) ;;
    esac
    seen="$seen$name "
    case "$stage" in
      post-translate) ;;
      *) printf '%s:%s: unknown stage: %s (post-translate)\n' "$file" "$n" "$stage" && problems=$((problems + 1)) ;;
    esac
    [ -n "$cmd" ] || {
      printf '%s:%s: %s has no command\n' "$file" "$n" "$name"
      problems=$((problems + 1))
    }
  done <"$file"
  [ "$problems" -eq 0 ] || return 1
  return 0
}

msoa_cmd_plugins() {
  local file sub="${1:-list}" name cmd
  file=$(msoa_plugins_file)
  case "$sub" in
    list | '')
      msoa_heading "MSoA plugins"
      msoa_field "file" "$file"
      if [ ! -f "$file" ]; then
        msoa_note "no plugin file: nothing runs after a translation"
        msoa_say "  Add one line per step:  name<TAB>post-translate<TAB>command"
        return 0
      fi
      if [ "$(msoa_plugins_field "$file" 'post-translate' | grep -c .)" -eq 0 ]; then
        msoa_note "no plugin registered for post-translate"
      else
        while IFS="$(printf '\t')" read -r name cmd; do
          [ -n "$name" ] || continue
          msoa_say "  post-translate  $name  $cmd"
        done <<EOF
$(msoa_plugins_field "$file" 'post-translate')
EOF
      fi
      return 0
      ;;
    check)
      if msoa_plugins_check "$file"; then
        msoa_ok "$file parses"
      else
        return 1
      fi
      return 0
      ;;
    *)
      msoa_die "usage: msoa plugins [list|check]"
      ;;
  esac
}
