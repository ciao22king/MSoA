# shellcheck shell=bash
#
# MSoA — command line surface.

msoa_cmd_version() {
  printf 'msoa %s\n' "$MSOAg_VERSION"
  printf 'MSoA - More Support of Apps\n'
  if [ "$MSOAg_VERSION" = "dev" ]; then
    printf 'version: no release tag installed (msoa --selfupdate installs the latest release)\n'
  fi
  if [ "$(uname -s)" = "Darwin" ]; then
    printf 'host: %s\n' "$(msoa_describe_host)"
  fi
}

msoa_cmd_help() {
  local topic="${1:-}"
  if [ "$topic" = "translate" ] || [ "$topic" = "install" ] || [ "$topic" = "run" ]; then
    cat <<'EOF'
msoa translate <app|dmg|zip|pkg> [options]

Produces a copy of the app that can pass the launch gate on this macOS.

Options:
  --target <version>     Gate the app at this macOS version (default: current)
  --format app|dmg|auto  Rebuild the result as .app or .dmg (default: like the input)
  --output, -o <dir>     Where to write the result (default: ~/Applications/MSoA)
  --frameworks <dir>     Extra directory with replacement frameworks/dylibs
  --fetch / --no-fetch   When a third-party framework is missing: use a build
                         already on this Mac (Homebrew, MacPorts,
                         MSOA_LIBRARY_PATH), else fetch an open-source release,
                         adapt it to this macOS and add it to
                         ~/.msoa/frameworks; if nothing arrives, name the
                         open-source projects to build it from
                         (install does this)
  --desktop / --no-desktop
                         Put a launcher on the Desktop named "<App> (MSoA).app"
                         that keeps the app's own icon (install does this)
  --optimize             Thin universal payloads to this Mac's architecture
                         (install and run do this already)
  --no-optimize          Keep universal payloads
  --jobs <n>             Signing workers (default: one per core, max 8)
  --replace              Delete the original higher-version file once the new
                         artifact exists and verifies
  --keep-source          Never delete the original (default for translate/run)
                         (install deletes it unless you pass this)
  --force, -f            Replace an existing output
  --dry-run, -n          Analyse and report, write nothing
  --no-sign              Do not re-sign ad-hoc (the app will probably not launch)
  --keep-quarantine      Leave the com.apple.quarantine attribute in place
  --strict               Fail on unresolved dependencies or a failed signature
  --shim                 Build stub dylibs for system libraries this macOS does
                         not have, so the app starts instead of failing to load
EOF
    return 0
  fi

  if [ "$topic" = "convert" ]; then
    cat <<'EOF'
msoa convert <input> -e <zip|iso|dmg|exe|app> [options]

Carries the bytes from one container to another so an artifact built on one
OS opens on the other. Transport only: nothing is patched, lowered or
signed (that is what translate does).

The payload always travels as a zip. A .dmg outside macOS is ISO9660 content
with a .dmg extension, which mounts on a Mac. A .exe outside Windows is a
valid PE32 stub with the payload appended as a zip overlay: unzip it, or run
msoa convert app.exe -e zip to get the payload back.

The wrappers are built to look native on the target system. A payload that
already is a macOS .app is carried as that .app. Anything else becomes a real
.app bundle when -e app asks for one — Info.plist, PkgInfo, an .icns icon and
a launcher that expands the payload and opens it with Launch Services. A
payload that already is a single Windows .exe is carried unchanged instead of
being hidden behind a stub, so it runs natively.

Options:
  -e, --to, --ext, --format <ext>  Target container: zip, iso, dmg, exe, app
  --output, -o <dir>      Where to write the result (default: ~/Applications/MSoA)
  --force, -f             Replace an existing output
  --dry-run, -n           Show what would happen, write nothing

Examples:
  msoa convert MyApp.app -e dmg       # mountable on a Mac, built anywhere
  msoa convert MyApp.app -e exe       # PE32 stub + zip overlay
  msoa convert setup.exe -e zip       # the payload back out
  msoa convert image.iso -e app       # unwrap the bundle inside
  msoa convert setup.exe -e app       # a native macOS bundle around it
EOF
    return 0
  fi

  if [ "$topic" = "bench" ] || [ "$topic" = "benchmark" ]; then
    cat <<'EOF'
msoa bench [--json] [--keep DIR]

MSoA-bench: what the optimiser's decisions are actually worth.

Twelve payloads — text, source, binary, skewed, mixed and zeros, each as a
single file and as a twenty-file tree — are generated from a seed, every plan
this host can run is measured on each one, and the plan the model picks is
scored against the best one measured. The score is the utility the choice earns
under the objective's own formula (log bytes gained, plus the speed term), not
"did it pick the plan I wrote down": the benchmark measures, it does not replay.

Options:
  --json        The record: one row per case and objective, with payload digests
  --keep DIR    Keep the generated payloads there

The cases live in data/bench/cases.tsv and the generator, the formulas and the
record are shared with the Windows build, so `msoa bench --json` on macOS and on
Windows describe the same twelve payloads and can be compared decision by
decision. Published with the model: https://huggingface.co/datasets/Ciao22/MSoA-bench
EOF
    return 0
  fi

  if [ "$topic" = "ai" ] || [ "$topic" = "optimize" ] || [ "$topic" = "optimise" ]; then
    cat <<'EOF'
msoa optimize <path> [options]
msoa ai <path> [options]

MSoA-0.5B, the optimiser. It reads what you asked for instead of a flag:

  msoa optimize build/                  "make this smaller"
  msoa "compress this folder"           the same thing, in a sentence
  msoa optimize build/ --goal speed     "make this faster to unpack"

It profiles the payload (size, files, how compressible it is, cores), asks its
distilled model which plan wins for the objective it heard, runs that plan,
verifies the archive with unzip -t and reports the bytes and the time.

Options:
  --goal size|speed|balanced  Objective (default: read from the sentence)
  --dry-run, -n               Show the ranked plans, write nothing
  --output, -o <dir>          Where to write the archive
  --force, -f                 Replace an existing output
  --strip-junk                Drop *.DS_Store and __MACOSX/* when packing a tree
  --web                       Also search the web for how to optimise this kind
  --learn <question>          Research a question with curl and save a note
  --fetch                     With --learn, also read the top result
  --knowledge, -k             List what has been learned so far
  --train                     Rebuild the dataset and retrain (needs python3)
  --pull                      Download the trained model from Hugging Face
  --json                      Print the plan record as JSON

The model decision is data/ai/student.tsv, a 785-parameter network trained on
measured zip runs (msoa ai --train rebuilds it, msoa ai --pull fetches the
published one). The 0.5B backbone it was distilled from is described in
data/ai/msoa-0.5b.json; the weights are not shipped, the student is what runs.
Model page: https://huggingface.co/Ciao22/MSoA-0.5B
EOF
    return 0
  fi

  if [ "$topic" = "shim" ] || [ "$topic" = "revert-shim" ]; then
    cat <<'EOF'
msoa shim <app> [--dry-run] [--trace] [--emit-source <dir>]
msoa revert-shim <app>

When an app links a system library this macOS never shipped, dyld stops before
main(): "Library not loaded: /System/Library/Frameworks/Charts.framework/...".
Lowering the deployment target cannot help, because the library is not there.

shim builds a stand-in dylib for every missing library, with the same role in
the load commands. A symbol MSoA can rebuild from public documentation gets a
real implementation (docs/shim-api-priority.md lists them); a constant the app
dereferences is exported as zeroed data; anything else is a stub that returns
NULL. The load commands are rewritten to @rpath, the frameworks rpath is added
and the bundle is re-signed. The app then starts: code paths that never touch the
missing API work, the ones that do degrade.

Every stubbed library and symbol is printed and recorded in
Contents/Resources/.msoa-shim. This is not a backport: Apple's implementation does not
exist on your macOS, so a feature that needs it stays broken.

Options:
  --dry-run, -n          List what would be stubbed, build nothing
  --trace                Build stubs that report every call they receive:
                         MSOA_SHIM_LOG=<file> msoa-run  ->  log + stderr
                         Without that variable the stubs stay silent
  --emit-source <dir>    Keep the generated C, one file per stub, plus an
                         index.tsv of library -> stub -> symbol count

Each stub dylib answers every symbol the app asks for, so the app resolves
regardless of which library it expected the symbol from. The result is written
to Contents/Resources/.msoa-shim, Contents/Resources/.msoa-shim.json and printed; the manifest says
which symbols were rebuilt and which return NULL. shim verifies its own work:
after patching it plans the bundle again and fails loudly if a load command
still points at a missing library. msoa scan prints the same distinction before
the launch.

revert-shim restores the original load commands and deletes the stub dylibs and
both manifests.
EOF
    return 0
  fi

  if [ "$topic" = "compat" ] || [ "$topic" = "plan" ]; then
    cat <<'EOF'
msoa compat <app|dmg|zip|pkg> [--json]

The step between scan and translate: it says what would make this app run, item
by item, and the command that does it.

It reads the bundle once and classifies every dependency:

  installed        a system framework this macOS has          nothing to do
  in the bundle    @rpath / @executable_path                    nothing to do
  absent           a system framework this macOS never had     the shim can stand in
  missing          a third-party dylib not in the bundle        needs a framework pack

With that and the launch gate it prints a verdict:

  ready                   it can open as it is
  translatable            only LSMinimumSystemVersion / Mach-O minos are in the way
  translatable-with-shim  the gate is patchable, absent libraries need stubs
  needs-packs             third-party libraries are missing first
  blocked                 no slice for this Mac's CPU; nothing can fix that

Options:
  --json                 Print the plan as schema-1 JSON and nothing else,
                         for scripts, wrappers and bug reports

The JSON carries the same fields: app, host, requires, architectures, gate,
frameworks[], libraries[], verdict, plan[] and the suggested command.
EOF
    return 0
  fi

  if [ "$topic" = "self-update" ] || [ "$topic" = "selfupdate" ] || [ "$topic" = "version" ]; then
    cat <<'EOF'
msoa self-update [--dry-run]        (also: msoa --selfupdate)

Installs the newest published GitHub release of MSoA.

MSoA carries no version number of its own: install.sh writes the release tag it
installed to <prefix>/share/msoa/VERSION and `msoa version` reads it. A plain git
checkout has no tag, so it reports "dev". The number is set by the release, not
by the code.

self-update asks GitHub for releases/latest, compares that tag with the installed
one and reinstalls it through the same install.sh, so the binary, the libraries
and VERSION stay in step. When the repository has no release yet it falls back
to the main branch and says so.

Options:
  --dry-run, -n          Show which release would be installed, change nothing
EOF
    return 0
  fi

  if [ "$topic" = "update" ] || [ "$topic" = "update-all" ] || [ "$topic" = "sysupdate" ]; then
    cat <<'EOF'
msoa update <app|name> [--dry-run | --check]
msoa update-all [--dry-run | --check]
msoa sysupdate [--dry-run]

update takes an installed app — a path, a name ("Some App") or a bundle id —
reads its SUFeedURL (Sparkle), picks the newest release whose minimum macOS this
Mac satisfies, translates it and swaps it in place. The new build is prepared
beside the old one and only moved in after it verifies, so a failed update
leaves the installed app untouched. msoa "/Applications/Some App.app" --update
is the same command. An app with no feed is reported as such.

update-all does the same for every app MSoA recorded (see: msoa history),
continues past failures and prints a summary.

sysupdate refreshes the framework compatibility table from the MSoA repository,
then lowers the deployment target of every library in the framework packs
(~/.msoa/frameworks by default) that asks for a newer macOS. Originals are kept
as *.msoa-orig and the adapted copies are signed ad-hoc. Apple's own frameworks
and /System are never touched.

Options:
  --dry-run, -n          Show what would happen, download and change nothing
  --check, -c            Read the feed, report whether something newer exists
                         and install nothing (update and update-all)

Requests go through one network layer: retries and a timeout, a User-Agent that
GitHub accepts, the CDN mirror when raw.githubusercontent.com does not answer,
and a conditional cache for the compatibility table. A GitHub token lifts the
anonymous rate limit:

  MSOA_GITHUB_TOKEN=<token>   authenticate GitHub API calls
  MSOA_OFFLINE=1              make no request at all
  MSOA_MIRROR=off             never fall back to the CDN mirror
  MSOA_CACHE_TTL=<seconds>    how long a downloaded table stays fresh
  MSOA_NET_TIMEOUT=<seconds>  per-request timeout (default 30)
  MSOA_NET_RETRIES=<n>        retries after a transient failure (default 2)

Check the whole path first with:  msoa online
EOF
    return 0
  fi

  if [ "$topic" = "online" ] || [ "$topic" = "net" ]; then
    cat <<'EOF'
msoa online [--json] [--no-feeds] [--strict] [--timeout <s>]

Tells you whether MSoA can reach what it talks to, instead of leaving you to
guess from a failed update:

  * GitHub's release API, used by msoa self-update
  * the compatibility table, used by msoa sysupdate
  * the CDN mirror of that table
  * the Sparkle update feed of every app MSoA has translated

Nothing is downloaded, installed or changed: this is a report. It prints the
HTTP status and the time each endpoint took, and names the mirror when a request
was served by one.

Options:
  --json                 schema-1 JSON instead of prose, for scripts
  --no-feeds             skip the per-app update feeds
  --strict               exit 1 when an endpoint failed
  --timeout <s>          per-request timeout (default 30)

Environment:
  MSOA_OFFLINE=1         report offline mode instead of making a request
  MSOA_GITHUB_TOKEN      authenticated GitHub requests, so a shared IP does not
                         hit the anonymous 60 requests/hour limit. The token is
                         never printed or written down.
  MSOA_MIRROR=off        never fall back to cdn.jsdelivr.net
  MSOA_ONLINE_FEEDS=<n>  how many app feeds to probe (default 25)

Every request shares one layer (05-net.sh): retries with a timeout, a real
User-Agent, an optional GitHub token, the mirror, a conditional cache and the
offline switch. msoa online shows what that layer sees.
EOF
    return 0
  fi

  cat <<'EOF'
msoa - More Support of Apps

Run an app or installer built for a newer macOS on the macOS you actually have.

Usage:
  msoa <command> [options]

Commands:
  detect                     This Mac's macOS version, codename and architecture
  hardware                   What MSoA detected and how it tunes translation
  doctor                     Check that every tool MSoA needs is present
  scan <app|dmg|zip|pkg>     Report whether an app can run here, change nothing
  inspect <app|dmg|zip|pkg>  Full report: versions, architectures, dependencies
  compat <app|dmg|zip|pkg>   What it would take to run here, and the command
                             that does it (--json for scripts)
  frameworks <app>           Bundled frameworks found inside the app
                             (--json for scripts)
  apps                       List the catalogue of hard-to-translate apps
                             (--json, --query <text>)
  translate <input>          Produce a copy that can launch on this macOS
  install <input>            One command: translate, fetch missing frameworks,
                             optimise for this Mac, install into /Applications,
                             drop the installer and put an icon on the Desktop
  run <input>                Translate, optimise, then launch
  convert <input> -e <ext>   Carry bytes to another container (zip, iso, dmg,
                             exe, app)
  bench                      MSoA-bench: score the optimiser's decisions on any host; patches nothing
  optimize <path>            MSoA-0.5B: work out the best compression plan for
                             this payload and the objective you asked for
                             (also: ai, optimize, or just say the sentence)
  shim <app>                 Stub system libraries this macOS lacks so the app
                             starts (those features then get NULL)
  revert-shim <app>          Put the original library links back
  plugins                    Third-party steps a translation runs, from
                             ~/.msoa/plugins.tsv (list, or check the file)
  update <app|name>          Update an app to its newest usable version
  update-all                 Update every app MSoA has translated
  sysupdate                  Refresh the compatibility table and adapt the
                             framework packs to this macOS
  online                     Check the network MSoA uses: GitHub, the table, the
                             mirror and the update feed of every app it knows
  revert <app>               Undo a translation (restores the original Info.plists)
  history                    Past translations and their reports
  frameworks                 Where MSoA looks for replacement frameworks
  self-update                Install the latest GitHub release (also: --selfupdate)
  uninstall [--purge]        Remove MSoA from this Mac
  version                    Print the MSoA version
  help [command]             This text

translate options:
  --target <version>     Gate the app at this macOS version instead of the current one
  --format app|dmg|auto  Rebuild the result as .app or .dmg (default: like the input)
  --output, -o <dir>     Where to write the result (default: ~/Applications/MSoA)
  --frameworks <dir>     Extra directory with replacement frameworks/dylibs
  --fetch / --no-fetch   When a third-party framework is missing: use a build
                         already on this Mac (Homebrew, MacPorts,
                         MSOA_LIBRARY_PATH), else fetch an open-source release,
                         adapt it to this macOS and add it to
                         ~/.msoa/frameworks; if nothing arrives, name the
                         open-source projects to build it from
                         (install does this)
  --desktop / --no-desktop
                         Put a launcher on the Desktop named "<App> (MSoA).app"
                         that keeps the app's own icon (install does this)
  --optimize             Thin universal payloads to this Mac's architecture
                         (install and run do this already)
  --no-optimize          Keep universal payloads
  --jobs <n>             Signing workers (default: one per core, max 8)
  --replace              Delete the original higher-version file after success
  --keep-source          Never delete the original (default for translate/run)
                         (install deletes it unless you pass this)
  --force, -f            Replace an existing output
  --dry-run, -n          Show what would happen, write nothing
  --no-sign              Do not re-sign ad-hoc (the app probably will not launch)
  --keep-quarantine      Leave the com.apple.quarantine attribute in place
  --strict               Fail on unresolved dependencies or a failed signature
  --shim                 Build stub dylibs for system libraries this macOS does
                         not have, so the app starts instead of failing to load

convert options:
  -e, --to, --ext, --format <ext>  Target container: zip, iso, dmg, exe, app
  --output, -o <dir>      Where to write the result (default: ~/Applications/MSoA)
  --force, -f            Replace an existing output
  --dry-run, -n          Show what would happen, write nothing

Examples:
  msoa install ~/Downloads/SomeApp-12.dmg   # usually the only one you need
  msoa install SomeApp.dmg --no-desktop     # no icon on the Desktop
  msoa --update "Some App"                  # newest version, translated
  msoa --update "Some App" --check           # is there anything newer?
  msoa "/Applications/Some App.app" --update   # the same thing
  msoa --update-all                         # every app MSoA has translated
  msoa online                               # can MSoA reach GitHub at all?
  msoa --sysupdate                          # table + framework packs
  msoa --selfupdate                         # newest MSoA release
  msoa scan ~/Downloads/SomeApp.dmg
  msoa compat ~/Downloads/SomeApp.dmg      # the plan, before changing anything
  msoa translate ~/Downloads/SomeApp.dmg
  msoa translate Old.app --target 10.15.7 --frameworks ~/frameworks
  msoa translate App.app --format dmg
  msoa run ~/Downloads/SomeApp.dmg
  msoa convert MyApp.app -e dmg        # transport wrapper, built on any host
  msoa convert setup.exe -e zip        # the payload back out

Updates follow the app's own SUFeedURL (Sparkle). An app without a feed is
reported as such; download its installer and run msoa install instead. update,
update-all and sysupdate accept --dry-run.

Translation lifts the version gate, rebinds third-party libraries you supply and
re-signs the bundle. It cannot add APIs that your macOS never had.
EOF
}

msoa_cmd_detect() {
  local v
  v=$(msoa_os_version)
  msoa_heading "MSoA detect"
  msoa_field "os" "$(msoa_os_name) $v ($(msoa_codename "$v"))"
  msoa_field "build" "$(msoa_os_build)"
  msoa_field "arch" "$(msoa_host_arch)"
  msoa_field "sip" "$(msoa_sip_status)"
  if [ "$(msoa_host_arch)" = "arm64" ]; then
    if msoa_rosetta_available; then
      msoa_field "rosetta 2" "available"
    else
      msoa_field "rosetta 2" "missing (softwareupdate --install-rosetta)"
    fi
  fi
  msoa_field "developer tools" "$(msoa_developer_tools)"
  msoa_field "output dir" "$MSOAg_DEFAULT_OUTPUT"
  msoa_field "framework packs" "$MSOAg_FW_DIRS"
}

msoa_cmd_hardware() {
  msoa_heading "MSoA hardware"
  msoa_hw_summary
  msoa_step "tuning for this Mac"
  msoa_hw_tuning
}

msoa_cmd_doctor() {
  local missing=0 tool dir n

  msoa_heading "MSoA doctor"
  msoa_field "msoa" "$MSOAg_VERSION"
  if [ "$MSOAg_VERSION" = "dev" ]; then
    msoa_note "no release tag installed (msoa --selfupdate installs the latest release)"
  fi
  msoa_field "root" "$MSOAg_ROOT"
  msoa_field "host" "$(msoa_describe_host)"

  msoa_step "hardware"
  msoa_hw_summary

  msoa_step "required tools"
  for tool in ditto codesign hdiutil xattr file find perl; do
    if msoa_have "$tool"; then
      msoa_ok "$tool"
    else
      msoa_warn "$tool is missing"
      missing=$((missing + 1))
    fi
  done
  if [ -x "$(msoa_plistbuddy)" ]; then
    msoa_ok "PlistBuddy"
  else
    msoa_warn "PlistBuddy is missing ($(msoa_plistbuddy))"
    missing=$((missing + 1))
  fi

  msoa_step "dependency analysis"
  if msoa_have otool && msoa_have lipo && msoa_have install_name_tool; then
    msoa_ok "otool, lipo and install_name_tool"
  else
    msoa_warn "Command Line Tools are incomplete: run xcode-select --install"
  fi

  msoa_step "shim (optional)"
  if msoa_have clang && msoa_have nm; then
    msoa_ok "clang and nm (needed for msoa shim)"
  else
    msoa_note "clang and nm are missing: msoa shim will not work (run: xcode-select --install)"
  fi

  msoa_step "packaging (optional)"
  if msoa_have pkgutil; then
    msoa_ok "pkgutil (needed to expand .pkg installers)"
  else
    msoa_note "pkgutil is missing: .pkg inputs will not be staged"
  fi

  msoa_step "framework packs"
  printf '%s' "$MSOAg_FW_DIRS" | tr ':' '\n' | while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    # shellcheck disable=SC2088 # the literal ~/ prefix is matched on purpose, then expanded by hand
    case "$dir" in
      "~/"*) dir="$HOME/${dir#\~/}" ;;
    esac
    if [ -d "$dir" ]; then
      n=$(find "$dir" -maxdepth 4 -type d -name '*.framework' 2>/dev/null | wc -l | tr -d ' ')
      msoa_ok "$dir ($n framework(s))"
    else
      msoa_note "$dir (not created yet)"
    fi
  done

  msoa_step "notes"
  if [ "$(msoa_sip_status)" = "enabled" ]; then
    msoa_note "SIP is on: MSoA does not need it off. It never touches /System."
  fi
  msoa_step "network"
  msoa_field "state" "$(msoa_net_state)"
  msoa_field "user agent" "$(msoa_net_user_agent)"
  if [ -n "$(msoa_net_token)" ]; then
    msoa_note "GitHub token is set: API requests are authenticated"
  else
    msoa_note "no GitHub token: api.github.com allows 60 requests/hour anonymously"
  fi
  msoa_note "check every endpoint with:  msoa online"

  msoa_note "translated apps live in $MSOAg_DEFAULT_OUTPUT"
  msoa_note "reports live in $MSOAg_STATE_DIR/reports"

  if [ "$missing" -gt 0 ]; then
    msoa_warn "$missing required tool(s) missing"
    return 1
  fi
  msoa_ok "MSoA is ready"
  return 0
}

msoa_cmd_framework_packs() {
  local dir n
  msoa_heading "MSoA framework packs"
  msoa_say "  Some apps link libraries Apple never shipped with your macOS."
  msoa_say "  Put compatible builds in a pack directory and MSoA rebinds them"
  msoa_say "  into the translated bundle automatically."
  msoa_say ""
  printf '%s' "$MSOAg_FW_DIRS" | tr ':' '\n' | while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    # shellcheck disable=SC2088 # the literal ~/ prefix is matched on purpose, then expanded by hand
    case "$dir" in
      "~/"*) dir="$HOME/${dir#\~/}" ;;
    esac
    if [ -d "$dir" ]; then
      n=$(find "$dir" -maxdepth 4 -type d -name '*.framework' 2>/dev/null | wc -l | tr -d ' ')
      printf '  %s %s (%s framework(s))\n' "$(msoa_paint green '[+]')" "$dir" "$n"
    else
      printf '  %s %s (missing)\n' "$(msoa_paint dim '[ ]')" "$dir"
    fi
  done
  msoa_say ""
  msoa_say "  Layout accepted inside a pack:"
  msoa_say "    <pack>/Foo.framework/Versions/A/Foo"
  msoa_say "    <pack>/libbar.1.dylib"
  msoa_say ""
  msoa_say "  Add one with:  msoa translate App.app --frameworks /path/to/pack"
  msoa_say "  or drop it in: mkdir -p ~/.msoa/frameworks"
}

msoa_repo_slug() { printf '%s\n' "${MSOA_REPO:-ciao22king/MSoA}"; }

# Latest published release tag (vX.Y.Z), or nothing when the repo has none.
# Leaves the API response in MSOAg_RELEASE_FILE so the caller can read the
# publication date and the asset list without a second request.
msoa_latest_release_tag() {
  local repo tag tmp
  repo=$(msoa_repo_slug)
  tmp=$(msoa_tmpdir)/release.json
  msoa_net_get "https://api.github.com/repos/$repo/releases/latest" "$tmp" || return 1
  MSOAg_RELEASE_FILE="$tmp"
  tag=$(msoa_net_json_field "$tmp" tag_name)
  case "$tag" in
    v[0-9]* | [0-9]*) printf '%s\n' "$tag" ;;
    *) return 1 ;;
  esac
}

msoa_cmd_self_update() {
  local repo ref url current tag dry=0 published tmp
  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run | -n | --check | -c) dry=1 ;;
      -*) msoa_die "unknown option: $1 (see: msoa help)" ;;
      *) msoa_die "self-update takes no arguments" ;;
    esac
    shift
  done
  msoa_require_macos
  msoa_have curl || msoa_die "curl is required to update"
  msoa_net_offline && msoa_die "offline mode (MSOA_OFFLINE=1): cannot check for a new release"

  repo=$(msoa_repo_slug)
  current="$MSOAg_VERSION"
  ref="${MSOA_REF:-main}"
  MSOAg_RELEASE_FILE=""

  if tag=$(msoa_latest_release_tag); then
    ref="$tag"
    msoa_field "latest release" "$tag"
    if [ -n "$MSOAg_RELEASE_FILE" ]; then
      published=$(msoa_net_json_field "$MSOAg_RELEASE_FILE" published_at)
      [ -n "$published" ] && msoa_field "published" "$published"
    fi
    if [ "${tag#v}" = "$current" ]; then
      msoa_ok "MSoA is already on the latest release ($current)"
      return 0
    fi
  else
    msoa_warn "no published release found on GitHub (${MSOAg_NET_ERROR:-empty response}); updating from $repo ($ref)"
  fi

  url="https://raw.githubusercontent.com/$repo/$ref/install.sh"
  msoa_field "installed" "$current"
  msoa_field "target" "$ref"
  case "$MSOAg_ROOT" in
    */share/msoa) ;;
    *) msoa_note "this is a source checkout: the update installs into $MSOAg_PREFIX" ;;
  esac
  if [ "$dry" = "1" ]; then
    msoa_note "dry run: would run $url with MSOA_REF=$ref"
    return 0
  fi

  # The installer is fetched to a file first: a 404 page or an HTML error must
  # never be piped into bash.
  tmp=$(msoa_tmpdir)
  if ! msoa_net_get "$url" "$tmp/install.sh"; then
    msoa_die "could not download $url (${MSOAg_NET_ERROR:-no response})"
  fi
  if ! MSOA_REF="$ref" MSOA_PREFIX="$MSOAg_PREFIX" bash "$tmp/install.sh"; then
    msoa_die "update failed; reinstall manually with the curl command from the README"
  fi
  msoa_ok "MSoA updated to ${ref#v}"
}

msoa_cmd_uninstall() {
  local purge=0 lib="$MSOAg_ROOT" bin
  while [ $# -gt 0 ]; do
    case "$1" in
      --purge) purge=1 ;;
      *) msoa_die "unknown option: $1" ;;
    esac
    shift
  done

  case "$lib" in
    */share/msoa) ;;
    *) msoa_die "refusing to uninstall: this is a source checkout, not an installation ($lib)" ;;
  esac

  bin="$MSOAg_PREFIX/bin/msoa"
  msoa_say "Removing $lib"
  rm -rf "$lib" || msoa_die "could not remove $lib"
  if [ -f "$bin" ] || [ -L "$bin" ]; then
    rm -f "$bin" || msoa_die "could not remove $bin"
  fi
  if [ "$purge" = "1" ]; then
    rm -rf "$MSOAg_STATE_DIR" 2>/dev/null || true
    msoa_say "Removed reports in $MSOAg_STATE_DIR"
  else
    msoa_say "Kept reports in $MSOAg_STATE_DIR (use --purge to remove them)"
  fi
  msoa_say "MSoA uninstalled."
}

msoa_main() {
  local cmd="${1:-help}" _msoa_arg
  # --help / --version as the first token must never fall through to the
  # "unknown command" branch or the --update probe.
  case "${1:-}" in
    --help | -h | help) msoa_cmd_help "${@:2}"; return $? ;;
    --version | -V | version) msoa_cmd_version "${@:2}"; return $? ;;
  esac
  [ $# -gt 0 ] && shift

  trap 'msoa_cleanup_run' EXIT INT TERM

  # "msoa SomeApp.app --update" means the same as "msoa --update SomeApp.app".
  case "$cmd" in
    -* | help | version | info | detect | hardware | hw | doctor | \
      scan | inspect | compat | translate | patch | convert | install | run | revert | \
      history | frameworks | apps | self-update | update | online | net | plugins | \
      shim | revert-shim | uninstall | ai | optimize | optimise | ottimizza | opt | bench) ;;
    *)
      for _msoa_arg in "$@"; do
        if [ "$_msoa_arg" = "--update" ]; then
          msoa_cmd_update "$cmd" "$@"
          return $?
        fi
      done
      ;;
  esac

  case "$cmd" in
    version | --version | -V | info) msoa_cmd_version "$@" ;;
    help | --help | -h) msoa_cmd_help "$@" ;;
    detect) msoa_cmd_detect "$@" ;;
    hardware | hw) msoa_cmd_hardware "$@" ;;
    doctor) msoa_cmd_doctor "$@" ;;
    scan) msoa_cmd_scan "$@" ;;
    inspect) msoa_cmd_inspect "$@" ;;
    compat | plan) msoa_cmd_compat "$@" ;;
    translate | patch) msoa_cmd_translate "$@" ;;
    convert) msoa_cmd_convert "$@" ;;
    install) msoa_cmd_install "$@" ;;
    run) msoa_cmd_run "$@" ;;
    shim) msoa_cmd_shim "$@" ;;
    revert-shim | unshim) msoa_cmd_revert_shim "$@" ;;
    update | --update) msoa_cmd_update "$@" ;;
    update-all | --update-all) msoa_cmd_update_all "$@" ;;
    sysupdate | --sysupdate) msoa_cmd_sysupdate "$@" ;;
    online | net | status) msoa_cmd_online "$@" ;;
    revert) msoa_cmd_revert "$@" ;;
    history) msoa_cmd_history "$@" ;;
    frameworks) msoa_cmd_frameworks "$@" ;;
    apps) msoa_cmd_apps "$@" ;;
    plugins) msoa_cmd_plugins "$@" ;;
    ai | optimize | optimise | ottimizza | opt) msoa_cmd_ai "$@" ;;
    bench) msoa_cmd_bench "$@" ;;
    self-update | selfupdate | --self-update | --selfupdate) msoa_cmd_self_update "$@" ;;
    uninstall) msoa_cmd_uninstall "$@" ;;
    *)
      # A sentence instead of a command: "msoa optimize build/" or
      # "msoa compress this folder". MSoA-0.5B takes over from there.
      if msoa_ai_is_request "$cmd $*"; then
        msoa_cmd_ai "$cmd" "$@"
        return $?
      fi
      msoa_err "unknown command: $cmd"
      msoa_cmd_help >&2
      exit 64
      ;;
  esac
}
