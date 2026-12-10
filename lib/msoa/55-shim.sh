# shellcheck shell=bash
#
# MSoA — compatibility shim ("make the app use the APIs this macOS has").
#
# When an app links a system library your macOS never shipped, dyld stops before
# main(): "Library not loaded: /System/Library/Frameworks/Charts.framework/…".
# Lowering minos does not help, because the library really is not there.
#
# The shim builds a stand-in dylib that carries the missing library's role:
# same install name, the symbols the app asks for, the load commands rewritten
# to point at it, and a fresh ad-hoc signature. The app then starts: every code
# path that does not touch the missing API works, the ones that do get a typed
# answer instead of a launch failure.
#
# A symbol gets one of three treatments, in this order:
#   1. rebuilt — MSoA has an implementation for it (lib/msoa/shim/registry.tsv),
#      compiled into the stub dylib from MSoA's own C, against public
#      documentation only. The API really works.
#   2. zeroed data — the symbol is a constant the app dereferences (a
#      CFStringRef, an NSString *), so it is emitted as 8 zero bytes. A function
#      stub here would hand the app a code address to read as a pointer.
#   3. NULL stub — nothing is known, so the function returns NULL. The app
#      degrades; it does not abort.
#
# MSoA prints which symbols got which treatment, and `msoa scan` says it before
# the launch. Nothing is silent.
#
# Three things make the result inspectable rather than magic:
#   --trace            the stubs and the rebuilt APIs report each call they
#                      receive, so you can see what the app actually reached
#   --emit-source DIR  keeps the generated C and the compat sources it used
#   Contents/Resources/.msoa-shim.json  the plan as data, for scripts and reports

MSOAg_OPT_SHIM=0
MSOAg_SHIM_LIBS=""
MSOAg_SHIM_SYMBOLS=""
MSOAg_SHIM_REBUILT=""
MSOAg_SHIM_STUBS=""
MSOAg_SHIM_ZEROED=""
MSOAg_SHIM_COMPAT_FILES=""
MSOAg_SHIM_COMPAT_FLAGS=""
MSOAg_SHIM_FALLBACK=0
MSOAg_SHIM_BUILT=0
MSOAg_SHIM_PATCHED=0
MSOAg_SHIM_TRACE=0
MSOAg_SHIM_EMIT=""

# Symbols that belong to the Objective-C/Swift runtime every macOS has: stubbing
# them would break the app rather than help it.
msoa_shim_protected_symbol() {
  case "$1" in
    _OBJC_CLASS_\$_NS*) return 0 ;;
    _OBJC_METACLASS_\$_NS*) return 0 ;;
    _objc_*) return 0 ;;
    _swift_*) return 0 ;;
    _\$sSo*) return 0 ;;
    _\$sSS* | _\$sSb* | _\$sSd* | _\$sSf* | _\$sSi* | _\$sSu*) return 0 ;;
  esac
  return 1
}

# Symbols a Mach-O defines (exported).
#
# The type column, not the flag, decides: `nm -gU` means "defined only" to
# Apple's nm, but not every nm agrees, and a symbol listed with type U must never
# count as provided — that mistake makes every undefined symbol look resolved and
# leaves the shim with nothing to stand in for.
msoa_shim_defined() { # <file>
  nm -g "$1" 2>/dev/null | awk 'NF >= 2 { t = $(NF - 1); if (t != "U" && t != "u") print $NF }'
}

# msoa_shim_source_files <source-name...> — the compat files to compile.
msoa_shim_source_files() {
  local reg name files out=""
  reg=$(msoa_shim_registry)
  [ -f "$reg" ] || return 0
  for name in $1; do
    files=$(awk -F'\t' -v want="$name" '$1 == "@source" && $2 == want { print $3 }' "$reg")
    [ -n "$files" ] || continue
    local IFS=','
    # shellcheck disable=SC2206
    for files in $files; do
      files="${files# }"
      files="${files% }"
      [ -n "$files" ] || continue
      out="$out $(msoa_shim_compat_dir)/$files"
    done
  done
  printf '%s' "$out"
}

# msoa_shim_source_flags <source-name...> — the frameworks those files link.
msoa_shim_source_flags() {
  local reg name frameworks w out=""
  reg=$(msoa_shim_registry)
  [ -f "$reg" ] || return 0
  for name in $1; do
    frameworks=$(awk -F'\t' -v want="$name" '$1 == "@source" && $2 == want { print $4 }' "$reg")
    [ -n "$frameworks" ] || continue
    for w in $(printf '%s' "$frameworks" | tr ',' ' '); do
      [ "$w" = "-" ] && continue
      out="$out -framework $w"
    done
  done
  printf '%s' "$out"
}

# msoa_shim_library_names <library-path> — the names dyld and the registry may
# use for one library: UniformTypeIdentifiers, libFoo.dylib, Foo.
msoa_shim_library_names() { # <library>
  local base
  base=$(basename "$1")
  printf '%s' "$base"
  case "$base" in
    lib*.dylib) printf ' %s' "${base#lib}" ; printf ' %s' "${base%.dylib}" ;;
    *.dylib) printf ' %s' "${base%.dylib}" ;;
  esac
}

# msoa_shim_library_present <path>
#
# Can dyld load this library here? A plain test for the file is wrong from Big
# Sur on: the system libraries live in the dyld shared cache, so Foundation
# itself is not a file on disk. Answering "missing" there would hand Foundation
# and CoreFoundation to the stub generator, and the app would start against fake
# system frameworks — which is exactly how it crashed.
#
# So dyld is asked, through a one-line dlopen probe built with the same clang the
# rest of the shim needs. Without clang there is nothing to build anyway, and the
# answer falls back to the file test.
msoa_shim_library_present() { # <path>
  local dep="$1"
  [ -n "$dep" ] || return 1
  [ -e "$dep" ] && return 0
  case "$dep" in
    /usr/lib/* | /System/Library/* | /System/iOSSupport/*) ;;
    *) return 1 ;;
  esac
  [ -n "${MSOAg_SHIM_PROBE:-}" ] && [ -x "$MSOAg_SHIM_PROBE" ] || return 1
  "$MSOAg_SHIM_PROBE" "$dep" >/dev/null 2>&1
}

# msoa_shim_build_probe <dir> — the dlopen probe, once per run.
msoa_shim_build_probe() { # <dir>
  local dir="$1" src="$1/loadprobe.c" bin="$1/loadprobe"
  msoa_have clang || return 1
  {
    printf '#include <dlfcn.h>\n'
    printf 'int main(int argc, char **argv) {\n'
    printf '  if (argc < 2) { return 2; }\n'
    printf '  return dlopen(argv[1], RTLD_LAZY) ? 0 : 1;\n'
    printf '}\n'
  } >"$src" || return 1
  clang -w -o "$bin" "$src" >/dev/null 2>&1 || return 1
  printf '%s\n' "$bin"
}

# Symbols the C runtime provides on every macOS: never the shim's to replace.
#
msoa_shim_runtime_symbol() { # <symbol>
  case "$1" in
    _malloc | _calloc | _realloc | _reallocf | _free) return 0 ;;
    _printf | _fprintf | _sprintf | _snprintf | _vfprintf | _vsnprintf) return 0 ;;
    _puts | _putchar | _perror | _fopen | _fclose | _fread | _fwrite) return 0 ;;
    _strlen | _strcmp | _strncmp | _strcpy | _strncpy | _strcat) return 0 ;;
    _strchr | _strrchr | _strstr | _strdup | _strtol | _atoi) return 0 ;;
    _memcpy | _memmove | _memset | _memcmp | _bzero | _bcmp) return 0 ;;
    _abort | _exit | __exit | _atexit | _getenv | _setenv | _unsetenv) return 0 ;;
    _sleep | _usleep | _getpid | _sysctl | _gettimeofday | _clock_gettime) return 0 ;;
    _dispatch_* | _os_* | _pthread_* | _Block_* | _dyld_* | _dlopen) return 0 ;;
    _dlsym | _dlclose | _dlerror | _arc4random | _arc4random_buf) return 0 ;;
  esac
  return 1
}

# Symbols a Mach-O does not resolve itself, minus everything the system runtime
# provides.
#
# This has to be precise: a stub dylib that defines malloc, printf or strlen
# shadows them for its own code — including the rebuilt APIs — and takes the
# process down instead of degrading. `nm -m` names the library each undefined
# symbol comes from, which is how those are told apart from a real missing
# framework.
msoa_shim_undefined() { # <macho>
  local out sym
  out=$(nm -m "$1" 2>/dev/null | awk -v missing=" ${MSOAg_SHIM_MISSING_NAMES:-} " '
    $0 !~ /\(undefined\)/ { next }
    {
      from = ""
      name = ""
      for (i = 1; i < NF; i++) {
        if ($i == "(from") {
          from = $(i + 1)
          sub(/\)$/, "", from)
          name = $(i - 1)
        }
      }
      if (name == "") { next }
      if (missing != "") { if (index(missing, " " from " ") == 0) { next } }
      if (from == "libSystem" || from ~ /^libsystem_/) { next }
      if (from == "libobjc" || from == "libdyld" || from == "libdispatch") { next }
      if (from ~ /^libc\+\+/ || from == "libunwind" || from == "libcompiler_rt") { next }
      print name
    }')
  if [ -z "$out" ]; then
    out=$(nm -u "$1" 2>/dev/null | awk 'NF >= 2 { t = $(NF - 1); if (t == "U" || t == "u") print $NF }')
  fi
  printf '%s\n' "$out" | sed '/^$/d' | sort -u | while IFS= read -r sym; do
    msoa_shim_runtime_symbol "$sym" && continue
    printf '%s\n' "$sym"
  done | sort -u
}

# The compat sources and the registry that ship with MSoA. install.sh copies the
# whole tree, so both are next to this file on an installed copy too.
msoa_shim_compat_dir() {
  printf '%s/shim\n' "$MSOAg_LIB"
}

msoa_shim_registry() {
  printf '%s/registry.tsv\n' "$(msoa_shim_compat_dir)"
}

# msoa_shim_coverage <symbols-file> <outdir>
#
# Sorts the app's unresolved symbols into rebuilt / zeroed / stubbed, using the
# registry, and resolves which compat sources and Apple frameworks the rebuilt
# ones need. Writes into <outdir>:
#   implemented       framework, c-name, kind, returns, source   (TAB-separated)
#   implemented.names c-names with an implementation
#   implemented.symbols  the same as Mach-O symbols
#   zeroed            c-names emitted as zeroed data
#   stubs             Mach-O symbols left as NULL stubs
#   sources           compat file, frameworks it links
# and sets MSOAg_SHIM_REBUILT, MSOAg_SHIM_STUBS, MSOAg_SHIM_ZEROED,
# MSOAg_SHIM_COMPAT_FILES and MSOAg_SHIM_COMPAT_FLAGS.
msoa_shim_coverage() {
  local symbols="$1" out="$2" reg files frameworks f w name oldifs
  local lib base names=""
  reg=$(msoa_shim_registry)
  : >"$out/implemented"
  : >"$out/zeroed"
  : >"$out/zeroed.frameworks"
  : >"$out/sources"

  # Only the framework that is actually missing may be rebuilt: a symbol from a
  # library this Mac has is resolved by the app itself and must not be shadowed.
  while IFS= read -r lib; do
    [ -n "$lib" ] || continue
    base=$(basename "$lib")
    names="$names $base"
    case "$base" in
      lib*.dylib)
        base="${base#lib}"
        names="$names ${base%.dylib}"
        ;;
      *.dylib) names="$names ${base%.dylib}" ;;
    esac
  done <<EOF
$MSOAg_SHIM_LIBS
EOF

  if [ -f "$reg" ]; then
    awk -F'\t' -v OFS='\t' -v out="$out" -v missing=" $names " '
      function strip(s) { return (substr(s, 1, 1) == "_") ? substr(s, 2) : s }
      FNR == NR {
        if ($0 == "" || substr($0, 1, 1) == "#") next
        if ($1 == "@source") { srcfile[$2] = $3; next }
        n++
        rfw[n] = $1; rname[n] = $2; rsrc[n] = $3; rkind[n] = $4; rret[n] = $5
        next
      }
      { seen[strip($0)] = 1 }
      END {
        for (i = 1; i <= n; i++) {
          if (rkind[i] == "data-prefix") continue
          if (!(rname[i] in seen)) continue
          if (index(missing, " " rfw[i] " ") == 0) continue
          used[rname[i]] = 1
          print rfw[i], rname[i], rkind[i], rret[i], rsrc[i] >> (out "/implemented")
        }
        for (i = 1; i <= n; i++) {
          if (rkind[i] != "data-prefix") continue
          if (index(missing, " " rfw[i] " ") == 0) continue
          for (sym in seen) {
            if (sym in used) continue
            if (index(sym, rname[i]) != 1) continue
            print sym >> (out "/zeroed")
            print rfw[i] >> (out "/zeroed.frameworks")
            used[sym] = 1
          }
        }
      }
    ' "$reg" "$symbols"
  fi

  cut -f2 "$out/implemented" 2>/dev/null | sort -u >"$out/real.names"
  sort -u "$out/zeroed" -o "$out/zeroed"
  cat "$out/real.names" "$out/zeroed" | sort -u >"$out/answer.names"
  sed 's/^_//' "$symbols" | sort -u >"$out/undef.names"
  comm -23 "$out/undef.names" "$out/answer.names" | sed 's/^/_/' >"$out/stubs"
  sed 's/^/_/' "$out/real.names" >"$out/implemented.symbols"
  sed 's/^/_/' "$out/zeroed" >"$out/zeroed.symbols"
  cat "$out/stubs" "$out/zeroed.symbols" | sort -u >"$out/stubbed.symbols"

  cut -f5 "$out/implemented" 2>/dev/null | sort -u >"$out/srcnames"
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    awk -F'\t' -v want="$name" \
      '$1 == "@source" && $2 == want { print $3 "\t" ($4 == "" ? "-" : $4) }' \
      "$reg" >>"$out/sources"
  done <"$out/srcnames"

  MSOAg_SHIM_COMPAT_FILES=""
  MSOAg_SHIM_COMPAT_FLAGS=""
  oldifs=$IFS
  IFS=','
  while IFS=$'\t' read -r files frameworks; do
    [ -n "$files" ] || continue
    for f in $files; do
      MSOAg_SHIM_COMPAT_FILES="$MSOAg_SHIM_COMPAT_FILES $(msoa_shim_compat_dir)/$f"
    done
    for w in $frameworks; do
      [ "$w" = "-" ] && continue
      MSOAg_SHIM_COMPAT_FLAGS="$MSOAg_SHIM_COMPAT_FLAGS -framework $w"
    done
  done <"$out/sources"
  IFS=$oldifs

  # shellcheck disable=SC2086
  if [ -n "$MSOAg_SHIM_COMPAT_FILES" ]; then
    MSOAg_SHIM_COMPAT_FILES=$(printf '%s\n' $MSOAg_SHIM_COMPAT_FILES | sort -u | tr '\n' ' ')
  fi
  # shellcheck disable=SC2086
  if [ -n "$MSOAg_SHIM_COMPAT_FLAGS" ]; then
    MSOAg_SHIM_COMPAT_FLAGS=$(printf '%s\n' $MSOAg_SHIM_COMPAT_FLAGS | paste -d' ' - - | sort -u | tr '\n' ' ')
  fi

  MSOAg_SHIM_REBUILT=$(cat "$out/implemented.symbols")
  MSOAg_SHIM_STUBS=$(cat "$out/stubs")
  MSOAg_SHIM_ZEROED=$(cat "$out/zeroed")
  return 0
}

# msoa_shim_plan <app>
# 0 = there is something to stub, 2 = nothing missing, 1 = cannot analyse.
msoa_shim_plan() {
  local app="${1%/}" tmp macho dep defined undef
  MSOAg_SHIM_LIBS=""
  MSOAg_SHIM_SYMBOLS=""
  MSOAg_SHIM_REBUILT=""
  MSOAg_SHIM_STUBS=""

  if ! msoa_have otool || ! msoa_have nm; then
    msoa_warn "otool and nm are required for the shim (run: xcode-select --install)"
    return 1
  fi

  tmp=$(msoa_tmpdir)
  MSOAg_SHIM_PROBE=$(msoa_shim_build_probe "$tmp" 2>/dev/null || true)
  msoa_macho_list "$app" >"$tmp/machos"
  if [ ! -s "$tmp/machos" ]; then
    msoa_warn "no Mach-O payloads found in $app"
    return 1
  fi

  # 1. Libraries this Mac does not have. Everything under /usr/lib lives in the
  # dyld shared cache and is always present; @rpath/@loader_path is in-bundle.
  while IFS= read -r macho; do
    msoa_macho_deps "$macho" >>"$tmp/deps"
  done <"$tmp/machos"
  sort -u "$tmp/deps" >"$tmp/deps.uniq"
  : >"$tmp/missing"
  MSOAg_SHIM_MISSING_NAMES=""
  while IFS= read -r dep; do
    [ -n "$dep" ] || continue
    case "$dep" in
      @*) continue ;;
      /usr/lib/* | /usr/libexec/*) continue ;;
    esac
    msoa_shim_library_present "$dep" && continue
    printf '%s\n' "$dep" >>"$tmp/missing"
    MSOAg_SHIM_MISSING_NAMES="$MSOAg_SHIM_MISSING_NAMES $(msoa_shim_library_names "$dep")"
  done <"$tmp/deps.uniq"

  if [ ! -s "$tmp/missing" ]; then
    return 2
  fi

  # 2. Undefined symbols that nothing the app links can provide.
  defined="$tmp/defined"
  undef="$tmp/undef"
  : >"$defined"
  while IFS= read -r macho; do
    msoa_shim_defined "$macho" >>"$defined"
  done <"$tmp/machos"
  while IFS= read -r dep; do
    [ -e "$dep" ] || continue
    msoa_shim_defined "$dep" >>"$defined"
  done <"$tmp/deps.uniq"
  sort -u "$defined" -o "$defined"

  : >"$undef"
  while IFS= read -r macho; do
    msoa_shim_undefined "$macho" >>"$undef"
  done <"$tmp/machos"
  sort -u "$undef" -o "$undef"

  comm -23 "$undef" "$defined" >"$tmp/unresolved" 2>/dev/null || cp "$undef" "$tmp/unresolved"
  : >"$tmp/symbols"
  while IFS= read -r sym; do
    [ -n "$sym" ] || continue
    msoa_shim_protected_symbol "$sym" && continue
    printf '%s\n' "$sym" >>"$tmp/symbols"
  done <"$tmp/unresolved"

  MSOAg_SHIM_LIBS=$(cat "$tmp/missing")
  MSOAg_SHIM_SYMBOLS=$(cat "$tmp/symbols")
  MSOAg_SHIM_PLAN_DIR="$tmp"
  if [ -z "$MSOAg_SHIM_SYMBOLS" ]; then
    msoa_warn "the missing libraries provide no symbol this app references: nothing to stub"
    return 1
  fi
  return 0
}

# msoa_shim_name <library> — the stub's file name in Contents/Frameworks.
msoa_shim_name() {
  printf 'libmsoa-shim-%s.dylib\n' \
    "$(printf '%s' "$(basename "$1")" | tr -c 'A-Za-z0-9._-' '-')"
}

# msoa_shim_write_c <out.c> <library> <stubs-file> <zeroed-file>
#
# The generated stand-in: a NULL-returning function per unknown symbol, an empty
# Objective-C root class per OBJC_CLASS symbol, and 8 zero bytes per constant.
# With --trace every stub first reports the call; msoa_compat_trace() below is
# the same reporter for the rebuilt APIs, which call it through compat.h.
msoa_shim_write_c() {
  local out="$1" lib="$2" stubs="$3" zeroed="$4" sym ident n=0
  {
    printf '/* MSoA compatibility shim - generated, not Apple code.\n'
    printf ' * stand-in for: %s\n' "$lib"
    printf ' * Functions below return NULL; data symbols below are zeroed pointers.\n'
    if [ "$MSOAg_SHIM_TRACE" = "1" ]; then
      printf ' * Built with --trace: export MSOA_SHIM_LOG=<file> to see the calls.\n'
    fi
    printf ' */\n\n'
    printf '#include <stdio.h>\n#include <stdlib.h>\n\n'
    if [ "$MSOAg_SHIM_TRACE" = "1" ]; then
      printf 'static void msoa_shim_hit(const char *library, const char *symbol) {\n'
      printf '  const char *log = getenv("MSOA_SHIM_LOG");\n'
      printf '  FILE *out;\n'
      printf '  if (log == 0 || *log == 0) { return; }\n'
      printf '  fprintf(stderr, "msoa-shim: %%s\\n", symbol);\n'
      printf '  out = fopen(log, "a");\n'
      printf '  if (out == 0) { return; }\n'
      printf '  fprintf(out, "%%s\\t%%s\\n", library, symbol);\n'
      printf '  fclose(out);\n'
      printf '}\n\n'
      printf '/* The rebuilt APIs report through here (see compat.h). */\n'
      printf 'void msoa_compat_trace(const char *library, const char *symbol) {\n'
      printf '  msoa_shim_hit(library, symbol);\n'
      printf '}\n\n'
    fi
  } >"$out" || return 1

  while IFS= read -r sym; do
    [ -n "$sym" ] || continue
    case "$sym" in
      _OBJC_CLASS_\$_*)
        ident="${sym#_OBJC_CLASS_\$_}"
        {
          printf '__attribute__((objc_root_class)) @interface %s\n@end\n' "$ident"
          printf '@implementation %s\n@end\n\n' "$ident"
        } >>"$out"
        ;;
      *)
        n=$((n + 1))
        {
          printf '__attribute__((visibility("default"))) void *msoa_stub_%d(void) __asm__("%s");\n' "$n" "$sym"
          if [ "$MSOAg_SHIM_TRACE" = "1" ]; then
            printf 'void *msoa_stub_%d(void) { msoa_shim_hit("%s", "%s"); return 0; }\n\n' "$n" "$lib" "$sym"
          else
            printf 'void *msoa_stub_%d(void) { return 0; }\n\n' "$n"
          fi
        } >>"$out"
        ;;
    esac
  done <"$stubs"

  while IFS= read -r sym; do
    [ -n "$sym" ] || continue
    n=$((n + 1))
    printf '__attribute__((visibility("default"))) const void *msoa_data_%d __asm__("_%s") = 0;\n' \
      "$n" "$sym" >>"$out"
  done <"$zeroed"
  printf '\n' >>"$out"
  return 0
}

# A file's non-empty lines as a JSON string array.
msoa_shim_json_array() { # <file>
  local first=1 line
  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    if [ "$first" = "1" ]; then first=0; else printf ', '; fi
    printf '"%s"' "$(msoa_json_escape "$line")"
  done <"$1"
}

# Contents/Resources/.msoa-shim.json — the plan as data, schema 1. Every stub
# dylib answers
# every symbol, so the per-library lists are the same lists; the per-library
# entries say which compat sources went into that dylib.
msoa_shim_write_json() { # <app> <arch> <minos> <true|false>
  local app="$1" arch="$2" minos="$3" verified="$4" out sep lib compat dir
  mkdir -p "$app/Contents/Resources" 2>/dev/null || true
  out="$app/Contents/Resources/.msoa-shim.json"
  # An older shim may have left its records loose in Contents/.
  rm -f "$app/Contents/.msoa-shim" "$app/Contents/.msoa-shim.json" 2>/dev/null || true
  dir="$MSOAg_SHIM_PLAN_DIR"
  compat=$(cut -f5 "$dir/implemented" 2>/dev/null | sort -u | paste -sd, -)
  {
    printf '{\n'
    printf '  "schema": 1,\n'
    printf '  "generator": "msoa %s",\n' "$(msoa_json_escape "$MSOAg_VERSION")"
    printf '  "app": "%s",\n' "$(msoa_json_escape "$app")"
    printf '  "architecture": "%s",\n' "$(msoa_json_escape "$arch")"
    printf '  "minos": "%s",\n' "$(msoa_json_escape "$minos")"
    printf '  "trace": %s,\n' "$([ "$MSOAg_SHIM_TRACE" = "1" ] && printf true || printf false)"
    printf '  "verified": %s,\n' "$verified"
    printf '  "fallback": %s,\n' "$([ "$MSOAg_SHIM_FALLBACK" = "1" ] && printf true || printf false)"
    printf '  "libraries": ['
    sep=""
    while IFS= read -r lib; do
      [ -n "$lib" ] || continue
      if [ -n "$sep" ]; then printf ','; fi
      sep=1
      printf '\n    {"path": "%s", "shim": "@rpath/%s", "compat": ' \
        "$(msoa_json_escape "$lib")" "$(msoa_json_escape "$(msoa_shim_name "$lib")")"
      if [ -n "$compat" ]; then
        printf '"%s"' "$(msoa_json_escape "$compat")"
      else
        printf 'null'
      fi
      printf ', "implemented": ['
      msoa_shim_json_array "$dir/implemented.symbols"
      printf '], "stubbed": ['
      msoa_shim_json_array "$dir/stubbed.symbols"
      printf ']}'
    done <<EOF
$MSOAg_SHIM_LIBS
EOF
    if [ -n "$sep" ]; then printf '\n  '; fi
    printf '],\n'
    printf '  "symbols": ['
    msoa_shim_json_array "$dir/implemented.symbols"
    if [ -s "$dir/implemented.symbols" ] && [ -s "$dir/stubbed.symbols" ]; then printf ', '; fi
    msoa_shim_json_array "$dir/stubbed.symbols"
    printf ']\n'
    printf '}\n'
  } >"$out" 2>/dev/null || {
    msoa_warn "could not write $out"
    return 1
  }
  return 0
}

# msoa_shim_apply <app> [target] [dry-run]
msoa_shim_apply() {
  local app="${1%/}" target="${2:-}" dry="${3:-0}"
  local lib name shimname fw src macho n=0 total_libs=0 sym_count=0 rebuilt=0
  local arch minver stubs_file zeroed_file all_symbols_file fallback_list
  local zeroed_symbols_file implemented_file zeroed_count
  local compat_files compat_flags trace_flag objc_flag build_ok

  MSOAg_SHIM_BUILT=0
  MSOAg_SHIM_PATCHED=0
  MSOAg_SHIM_FALLBACK=0
  MSOAg_SHIM_PLAN_DIR=""

  msoa_shim_plan "$app"
  case "$?" in
    0) ;;
    2)
      msoa_ok "every system library this app links exists on this macOS"
      return 0
      ;;
    *) return 1 ;;
  esac

  msoa_shim_coverage "$MSOAg_SHIM_PLAN_DIR/symbols" "$MSOAg_SHIM_PLAN_DIR"
  stubs_file="$MSOAg_SHIM_PLAN_DIR/stubs"
  zeroed_file="$MSOAg_SHIM_PLAN_DIR/zeroed"
  zeroed_symbols_file="$MSOAg_SHIM_PLAN_DIR/zeroed.symbols"
  implemented_file="$MSOAg_SHIM_PLAN_DIR/implemented.symbols"
  all_symbols_file="$MSOAg_SHIM_PLAN_DIR/symbols"
  fallback_list="$MSOAg_SHIM_PLAN_DIR/fallback-symbols"
  awk 'NR == FNR { z["_" $0] = 1; next } !($0 in z) { print }' \
    "$zeroed_file" "$all_symbols_file" >"$fallback_list"
  compat_files="$MSOAg_SHIM_COMPAT_FILES"
  compat_flags="$MSOAg_SHIM_COMPAT_FLAGS"
  trace_flag=""
  [ "$MSOAg_SHIM_TRACE" = "1" ] && trace_flag="-DMSOAG_SHIM_TRACE=1"
  # Blocks and message sends need the Objective-C front end; clang picks it by
  # file extension, and -fblocks is what every modern macOS has in libSystem.
  objc_flag=""
  # shellcheck disable=SC2086
  if printf '%s\n' $compat_files | grep -q '\.m$'; then
    objc_flag="-fblocks"
  fi

  total_libs=$(printf '%s' "$MSOAg_SHIM_LIBS" | grep -c .)
  sym_count=$(printf '%s' "$MSOAg_SHIM_STUBS" | grep -c .)
  rebuilt=$(printf '%s' "$MSOAg_SHIM_REBUILT" | grep -c .)
  zeroed_count=$(printf '%s' "$MSOAg_SHIM_ZEROED" | grep -c .)
  arch="${MSOA_ARCH:-$(msoa_host_arch)}"
  minver=$(msoa_normalize_version "${target:-$(msoa_os_version)}")
  [ -n "$minver" ] || minver=$(msoa_os_version)
  # clang will not emit an arm64 image below 11.0. The stub is ours and runs on
  # this Mac only, so it is built for the host architecture; float its minos up
  # instead of letting the build fail on an old deployment target.
  if [ "$arch" = "arm64" ] && ! msoa_version_ge "$minver" 11.0; then
    minver=11.0
  fi

  msoa_field "shim libraries" "$total_libs"
  msoa_field "shim symbols" "$((sym_count + rebuilt + zeroed_count))"
  msoa_field "rebuilt APIs" "$rebuilt"
  [ "$zeroed_count" -gt 0 ] && msoa_field "zeroed constants" "$zeroed_count"
  while IFS= read -r lib; do
    [ -n "$lib" ] || continue
    msoa_note "missing: $lib"
  done <<EOF
$MSOAg_SHIM_LIBS
EOF

  if [ "$dry" = "1" ]; then
    msoa_note "dry run: nothing was built"
    msoa_note "would write a stub dylib per missing library into Contents/Frameworks,"
    msoa_note "rebind those load commands to @rpath and re-sign the bundle"
    return 0
  fi
  if ! msoa_have clang; then
    msoa_warn "clang is required to build the shim (run: xcode-select --install)"
    return 1
  fi

  fw="$app/Contents/Frameworks"
  mkdir -p "$fw" || {
    msoa_warn "cannot create $fw"
    return 1
  }
  if [ -n "$MSOAg_SHIM_EMIT" ]; then
    if ! mkdir -p "$MSOAg_SHIM_EMIT" 2>/dev/null; then
      msoa_warn "cannot create the source directory $MSOAg_SHIM_EMIT"
      MSOAg_SHIM_EMIT=""
    fi
  fi

  while IFS= read -r lib; do
    [ -n "$lib" ] || continue
    name=$(basename "$lib")
    shimname=$(msoa_shim_name "$lib")
    src="$MSOAg_SHIM_PLAN_DIR/$shimname.c"
    # Only the sources this library needs. Compiling every compat file into every
    # stub dylib defines an Objective-C class once per dylib, and two definitions
    # of one class is a runtime hazard the system warns about and then crashes on.
    libnames=$(msoa_shim_library_names "$lib")
    # The table (framework, c-name, kind, returns, source), not the symbol list.
    libsrc=$(awk -F'\t' -v names="$libnames" '
      BEGIN { n = split(names, want, " ") }
      { for (i = 1; i <= n; i++) { if ($1 == want[i]) { print $5; break } } }
    ' "$MSOAg_SHIM_PLAN_DIR/implemented" | sort -u)
    compat_files=$(msoa_shim_source_files "$libsrc")
    compat_flags=$(msoa_shim_source_flags "$libsrc")
    lib_rebuilt=$(awk -F'\t' -v names="$libnames" '
      BEGIN { n = split(names, want, " ") }
      { for (i = 1; i <= n; i++) { if ($1 == want[i]) { c++; break } } }
      END { print c + 0 }
    ' "$MSOAg_SHIM_PLAN_DIR/implemented")

    msoa_shim_write_c "$src" "$lib" "$stubs_file" "$zeroed_file" || {
      msoa_warn "could not write the stub source for $name"
      continue
    }
    build_ok=0
    # shellcheck disable=SC2086
    if clang -w -dynamiclib -arch "$arch" -mmacosx-version-min="$minver" \
      -Wl,-install_name,"@rpath/$shimname" -o "$fw/$shimname" \
      -I"$(msoa_shim_compat_dir)" $trace_flag $objc_flag \
      "$src" $compat_files $compat_flags -lobjc 2>"$src.log"; then
      build_ok=1
    fi
    # The rebuilt APIs are MSoA's own source: if one of them does not compile on
    # this Mac, the app still has to start. Fall back to the NULL stubs, loudly.
    if [ "$build_ok" = "0" ] && [ -n "$compat_files" ]; then
      msoa_warn "the compat sources did not build for $name: $(head -n 1 "$src.log" 2>/dev/null)"
      msoa_warn "falling back to NULL stubs for this library"
      if msoa_shim_write_c "$src.fallback" "$lib" "$fallback_list" "$zeroed_file" &&
        clang -w -dynamiclib -arch "$arch" -mmacosx-version-min="$minver" \
          -Wl,-install_name,"@rpath/$shimname" -o "$fw/$shimname" \
          "$src.fallback" -lobjc 2>"$src.fallback.log"; then
        build_ok=1
        MSOAg_SHIM_FALLBACK=1
        cp "$src.fallback" "$src" 2>/dev/null || true
      fi
    fi
    if [ "$build_ok" = "0" ]; then
      msoa_warn "clang could not build the stub for $name: $(head -n 1 "$src.log" 2>/dev/null)"
      continue
    fi
    if [ -n "$MSOAg_SHIM_EMIT" ]; then
      if cp "$src" "$MSOAg_SHIM_EMIT/$shimname.c" 2>/dev/null; then
        printf '%s\t%s\t%s\n' "$lib" "$shimname" "$sym_count" \
          >>"$MSOAg_SHIM_EMIT/index.tsv"
      fi
    fi
    MSOAg_SHIM_BUILT=$((MSOAg_SHIM_BUILT + 1))
    msoa_ok "built $shimname ($sym_count NULL stub(s), $lib_rebuilt implemented, $zeroed_count zeroed)"

    while IFS= read -r macho; do
      [ -n "$macho" ] || continue
      msoa_macho_deps "$macho" | grep -Fxq "$lib" || continue
      if install_name_tool -change "$lib" "@rpath/$shimname" "$macho" 2>/dev/null; then
        n=$((n + 1))
      else
        msoa_warn "could not rebind $name in ${macho#$app/}"
      fi
    done <"$MSOAg_SHIM_PLAN_DIR/machos"

    if msoa_have install_name_tool; then
      while IFS= read -r macho; do
        [ -n "$macho" ] || continue
        install_name_tool -add_rpath "@executable_path/../Frameworks" "$macho" >/dev/null 2>&1 || true
      done <"$MSOAg_SHIM_PLAN_DIR/machos"
    fi
    if msoa_have codesign; then
      codesign --force --sign - "$fw/$shimname" >/dev/null 2>&1 || true
    fi
  done <<EOF
$MSOAg_SHIM_LIBS
EOF

  MSOAg_SHIM_PATCHED=$n
  # A stub dylib nobody loads is not a shim: say so instead of reporting success.
  if [ "$MSOAg_SHIM_BUILT" -gt 0 ] && [ "$n" -eq 0 ]; then
    msoa_warn "$MSOAg_SHIM_BUILT stub library(ies) were built but no load command points at them"
    msoa_warn "the app would still ask dyld for the libraries this macOS does not have"
    return 1
  fi

  mkdir -p "$app/Contents/Resources" 2>/dev/null || true
  {
    printf '# generated by msoa: stub libraries and symbols\n'
    printf '%s\n' "$MSOAg_SHIM_LIBS" | while IFS= read -r lib; do
      [ -n "$lib" ] && printf 'library\t%s\n' "$lib"
    done
    while IFS= read -r sym; do
      [ -n "$sym" ] && printf 'symbol\t%s\n' "$sym"
    done <"$stubs_file"
    while IFS= read -r sym; do
      [ -n "$sym" ] && printf 'zeroed\t%s\n' "$sym"
    done <"$zeroed_symbols_file"
    while IFS= read -r sym; do
      [ -n "$sym" ] && printf 'implemented\t%s\n' "$sym"
    done <"$implemented_file"
  } >"$app/Contents/Resources/.msoa-shim" 2>/dev/null || true

  msoa_ok "$MSOAg_SHIM_BUILT stub library(ies), $n load command(s) rebound"

  # 4. Check the result the same way dyld would: plan the patched bundle again.
  # Nothing may still point at a library this macOS does not have.
  verified=false
  if [ "$MSOAg_SHIM_BUILT" -gt 0 ]; then
    saved_libs="$MSOAg_SHIM_LIBS"
    saved_syms="$MSOAg_SHIM_SYMBOLS"
    saved_dir="$MSOAg_SHIM_PLAN_DIR"
    msoa_shim_plan "$app" >/dev/null 2>&1
    case "$?" in
      2)
        verified=true
        msoa_ok "verified: no load command points at a missing library any more"
        ;;
      *)
        msoa_warn "verified: a load command still points at a library this macOS lacks"
        ;;
    esac
    MSOAg_SHIM_LIBS="$saved_libs"
    MSOAg_SHIM_SYMBOLS="$saved_syms"
    MSOAg_SHIM_PLAN_DIR="$saved_dir"
  fi

  msoa_shim_write_json "$app" "$arch" "$minver" "$verified" || true
  if [ "$rebuilt" -gt 0 ]; then
    msoa_note "$rebuilt symbol(s) have a real implementation; everything else returns NULL"
  else
    msoa_warn "stubs return NULL: the app now starts, but whatever uses those APIs will not work"
  fi
  return 0
}

# msoa_shim_api_state <app> — what scan says before you launch or translate.
#
# For every system library this macOS lacks: does MSoA implement any of the API
# the app asks for, or is it all NULL? Prints nothing when nothing is missing.
msoa_shim_api_state() {
  local app="${1%/}" dir lib name n
  [ -n "$app" ] || return 0
  msoa_have otool && msoa_have nm || return 0
  msoa_shim_plan "$app" >/dev/null 2>&1
  case "$?" in
    0) ;;
    *) return 0 ;;
  esac
  dir="$MSOAg_SHIM_PLAN_DIR"
  msoa_shim_coverage "$dir/symbols" "$dir" >/dev/null 2>&1
  while IFS= read -r lib; do
    [ -n "$lib" ] || continue
    name=$(basename "$lib")
    case "$name" in
      *.dylib) name="${name%.dylib}" ;;
      *.framework) name="${name%.framework}" ;;
    esac
    n=$(awk -F'\t' -v f="$name" '$1 == f { c++ } END { print c + 0 }' "$dir/implemented")
    z=$(awk -v f="$name" '$1 == f { c++ } END { print c + 0 }' "$dir/zeroed.frameworks")
    if [ "$n" -gt 0 ]; then
      msoa_say "  Gate open, API rebuilt: $name — $n symbol(s) implemented by MSoA,"
      msoa_say "  the rest of that framework still returns NULL."
    elif [ "$z" -gt 0 ]; then
      msoa_say "  Gate open, API partial: $name — constants only, every function returns NULL."
    else
      msoa_say "  Gate open, API absent: $name — no implementation, every symbol returns NULL."
    fi
  done <<EOF
$MSOAg_SHIM_LIBS
EOF
}

# Where the shim keeps its own records. A bundle is allowed to hold data under
# Contents/Resources; a loose file directly in Contents/ is instead a nested code
# object that codesign neither signs nor seals — "code object is not signed at
# all / In subcomponent: …/Contents/.msoa-shim.json" — and that bites as soon as
# the bundle has a Resources envelope, which every real app has. Bundles shimmed
# before this moved are still read from where they were.
msoa_shim_record_path() {
  local app="${1%/}"
  if [ -f "$app/Contents/Resources/.msoa-shim" ]; then
    printf '%s/Contents/Resources/.msoa-shim' "$app"
  else
    printf '%s/Contents/.msoa-shim' "$app"
  fi
}

msoa_shim_manifest_path() {
  local app="${1%/}"
  if [ -f "$app/Contents/Resources/.msoa-shim.json" ]; then
    printf '%s/Contents/Resources/.msoa-shim.json' "$app"
  else
    printf '%s/Contents/.msoa-shim.json' "$app"
  fi
}

# msoa_shim_report <app> — what a shim left in this bundle, for inspect.
#
# Reads the TAB-separated record rather than the JSON: .msoa-shim is written by
# shim itself with nothing but printf, so inspect stays a pure-shell read even
# on a Mac with no interpreter installed.
# 0 = this bundle carries a shim, 1 = it does not.
msoa_shim_report() {
  local app="${1%/}" record kind value libs=0 syms=0 built=0 zeroed=0
  record=$(msoa_shim_record_path "$app")
  [ -f "$record" ] || return 1

  while IFS=$'\t' read -r kind value || [ -n "$kind" ]; do
    case "$kind" in
      library) libs=$((libs + 1)) ;;
      symbol) syms=$((syms + 1)) ;;
      zeroed) zeroed=$((zeroed + 1)) ;;
      implemented) built=$((built + 1)) ;;
    esac
  done <"$record"

  msoa_say ""
  msoa_say "  Compatibility shim:"
  msoa_field "record" "$record"
  msoa_field "stub libraries" "$libs"
  msoa_field "stub symbols" "$syms"
  [ "$zeroed" -gt 0 ] && msoa_field "zeroed constants" "$zeroed"
  [ "$built" -gt 0 ] && msoa_field "rebuilt symbols" "$built"
  if manifest=$(msoa_shim_manifest_path "$app") && [ -f "$manifest" ]; then
    msoa_field "manifest" "$manifest"
  fi
  while IFS=$'\t' read -r kind value || [ -n "$kind" ]; do
    [ "$kind" = "library" ] && [ -n "$value" ] && msoa_note "stub for $value"
  done <"$record"
  if [ "$built" -gt 0 ]; then
    msoa_note "rebuilt APIs: $(sed -n 's/^implemented\t//p' "$record" | paste -sd' ' -)"
  fi
  if [ "$syms" -gt 0 ] || [ "$zeroed" -gt 0 ]; then
    msoa_note "the stubs return NULL; undo with: msoa revert-shim \"$app\""
  fi
  return 0
}

msoa_cmd_shim() {
  local app="" dry=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run | -n) dry=1 ;;
      --trace) MSOAg_SHIM_TRACE=1 ;;
      --no-trace) MSOAg_SHIM_TRACE=0 ;;
      --emit-source)
        [ $# -ge 2 ] || msoa_die "--emit-source needs a directory"
        MSOAg_SHIM_EMIT="$2"
        shift
        ;;
      -*) msoa_die "unknown option: $1 (see: msoa help shim)" ;;
      *)
        [ -z "$app" ] || msoa_die "shim takes one app"
        app="$1"
        ;;
    esac
    shift
  done
  [ -n "$app" ] || msoa_die "usage: msoa shim <app> [--dry-run] [--trace] [--emit-source DIR]"
  msoa_require_macos
  msoa_is_app_bundle "$app" || msoa_die "not an app bundle: $app"
  app=$(msoa_abspath "${app%/}")

  msoa_heading "MSoA shim"
  msoa_field "app" "$app"
  msoa_field "host" "$(msoa_describe_host)"
  msoa_shim_apply "$app" "" "$dry" || exit 1
  if [ "$dry" = "1" ] || [ "$MSOAg_SHIM_BUILT" = "0" ]; then
    return 0
  fi
  msoa_step "re-signing the shimmed bundle"
  msoa_sign_bundle "$app" || msoa_warn "some payloads in the bundle could not be signed"
  if ! msoa_verify_bundle "$app"; then
    # The same rule as translate: never leave a bundle that the kernel would
    # kill. Reverting the shim puts the load commands back, and the previous
    # signature over them is then re-made here.
    msoa_err "the shimmed bundle does not verify: the app would be killed at launch"
    msoa_note "putting the bundle back the way it was"
    msoa_cmd_revert_shim "$app" >/dev/null 2>&1 ||
      msoa_warn "the shim could not be removed; run: msoa revert-shim \"$app\""
    return 1
  fi
  msoa_heading "Result"
  msoa_field "stub libraries" "$MSOAg_SHIM_BUILT"
  msoa_field "rebound" "$MSOAg_SHIM_PATCHED"
  msoa_field "manifest" "$(msoa_shim_manifest_path "$app")"
  [ -n "$MSOAg_SHIM_EMIT" ] && msoa_field "stub sources" "$MSOAg_SHIM_EMIT"
  msoa_say ""
  msoa_say "  Launch it and try the feature you need. If it is the feature that"
  msoa_say "  needs the missing API, it will be empty or crash there — the rest runs."
  if [ "$MSOAg_SHIM_TRACE" = "1" ]; then
    msoa_say "  To see which stubs the app actually reaches:"
    msoa_say "    MSOA_SHIM_LOG=~/Desktop/msoa-shim.log open \"$app\""
    msoa_say "  Every call is printed on stderr and appended to that file."
  else
    msoa_say "  To find out what it touches, rebuild with --trace and set MSOA_SHIM_LOG."
  fi
  msoa_say "  Undo with:  msoa revert-shim \"$app\""
}

# Put back the original load commands and drop the stubs.
msoa_cmd_revert_shim() {
  local app="" manifest lib shim macho n=0
  while [ $# -gt 0 ]; do
    case "$1" in
      -*) msoa_die "unknown option: $1" ;;
      *) app="$1" ;;
    esac
    shift
  done
  [ -n "$app" ] || msoa_die "usage: msoa revert-shim <app>"
  msoa_is_app_bundle "$app" || msoa_die "not an app bundle: $app"
  app=$(msoa_abspath "${app%/}")
  manifest=$(msoa_shim_record_path "$app")
  [ -f "$manifest" ] || msoa_die "no shim recorded in $app"

  while IFS=$'\t' read -r kind value || [ -n "$kind" ]; do
    [ "$kind" = "library" ] || continue
    [ -n "$value" ] || continue
    lib="$value"
    shim=$(msoa_shim_name "$lib")
    while IFS= read -r macho; do
      [ -n "$macho" ] || continue
      msoa_macho_deps "$macho" | grep -Fxq "@rpath/$shim" || continue
      if install_name_tool -change "@rpath/$shim" "$lib" "$macho" 2>/dev/null; then
        n=$((n + 1))
      else
        msoa_warn "could not restore $lib in ${macho#$app/}"
      fi
    done < <(msoa_macho_list "$app")
    rm -f "$app/Contents/Frameworks/$shim" 2>/dev/null || true
  done <"$manifest"
  rm -f "$manifest" "$app/Contents/Resources/.msoa-shim.json" \
        "$app/Contents/.msoa-shim" "$app/Contents/.msoa-shim.json" 2>/dev/null || true

  msoa_ok "$n load command(s) restored"
  if [ "$n" -gt 0 ]; then
    if msoa_sign_bundle "$app"; then
      msoa_ok "re-signed after removing the shim"
    else
      msoa_warn "the links are restored but the signature is incomplete"
      msoa_verify_bundle "$app" || return 1
    fi
  fi
}
