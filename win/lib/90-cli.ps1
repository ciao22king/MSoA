# MSoA for Windows — the command line surface.

function Invoke-MsoaVersion {
  param([string[]]$Arguments = @())
  Write-MsoaLine ('msoa {0}' -f $script:MsoaVersion)
  Write-MsoaLine $script:MsoaTagline
  if ($script:MsoaVersion -eq 'dev') {
    Write-MsoaLine 'version: no release tag installed (msoa self-update installs the latest release)'
  }
  Write-MsoaLine ('host: {0}' -f (Get-MsoaHostDescription))
  Write-MsoaLine ('powershell: {0}' -f $PSVersionTable.PSVersion.ToString())
  return 0
}

# ---------------------------------------------------------------------------
# help
# ---------------------------------------------------------------------------

function Show-MsoaHelp {
  param([string]$Topic = '')

  switch -regex ($Topic) {
    '^(bench|benchmark)$' {
      Write-MsoaLine @'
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

The cases, the generator and the record are the same files the macOS build
runs, so `msoa bench --json` on both describes the same twelve payloads and can
be compared decision by decision. Published with the model:
https://huggingface.co/datasets/Ciao22/MSoA-bench
'@
      return 0
    }
    '^(optimize|optimise|ottimizza|ai|opt)$' {
      Write-MsoaLine @'
  msoa optimize <path> [options]
  msoa ai <path> [options]

MSoA-0.5B, the optimiser. It reads what you asked for instead of a flag:

  msoa optimize build\                  "make this smaller"
  msoa "compress this folder"           the same thing, in a sentence
  msoa optimize build\ --goal speed     "make this faster to unpack"

It profiles the payload (size, files, how compressible it is, cores), asks its
distilled model which plan wins for the objective it heard, runs that plan,
verifies the archive and reports the bytes and the time.

Options:
  --goal size|speed|balanced  Objective (default: read from the sentence)
  --dry-run, -n               Show the ranked plans, write nothing
  --output, -o <dir>          Where to write the archive
  --force, -f                 Replace an existing output
  --strip-junk                Drop *.DS_Store and __MACOSX\* when packing
  --pull                      Download the trained model from Hugging Face
  --json                      Print the plan record as JSON

The plans are the ones the macOS build ranks: store, deflate 1, deflate 6,
deflate 9 and bzip2 9. A host with a bsdtar that can write zip at a chosen
level gets all five; plain .NET zip has no level knob and no bzip2, so there
the model chooses between store and the default deflate and says so.

The model is data/ai/student.tsv, 785 parameters, the same file the macOS
build runs (msoa ai --pull fetches it: https://huggingface.co/Ciao22/MSoA-0.5B).
Training it needs python3 and the measurement tree, which this port does not
ship: here the trained model is downloaded, not fitted.

  msoa optimize build\ --dry-run
  msoa "compress this folder" --goal speed
'@
      return 0
    }
    '^(translate|patch|install)$' {
      Write-MsoaLine @'
msoa translate <app.exe|package.msix> [options]

Produces a copy that Windows will accept on this PC, and says exactly what it
changed. There are three things translation can change, and no others:

  * an MSIX/APPX package: TargetDeviceFamily MinVersion in AppxManifest.xml,
    the gate Windows enforces when it installs the package
  * an .exe manifest: maxversiontested, and requestedExecutionLevel with
    --as-invoker
  * the PE header: the Windows version and subsystem the file advertises

Options:
  --target <build|version>  Gate the app at this Windows (default: this PC)
  --output, -o <dir>        Where to write the result (default: %LOCALAPPDATA%\MSoA\apps)
  --as-invoker              Lower requestedExecutionLevel to asInvoker, so the
                            app runs as the current user instead of demanding
                            administrator
  --manifest-os <name>      Rewrite supportedOS to vista, win7, win8, win81 or
                            win10 (the app then sees the older Windows itself)
  --no-pe                   Leave the PE header alone
  --layer <NAME|auto>       Record a compatibility layer for the copy (and put
                            it in the .msoa.cmd launcher)
  --replace                 Delete the original once the copy verifies
  --force, -f               Replace an existing output
  --dry-run, -n             Analyse and report, write nothing
  --strict                  Exit 1 when a check after writing does not hold
  --no-pack                 MSIX: leave the unpacked folder, do not call makeappx
  --no-fetch                Do not look for a missing DLL at all; report it
                            (default: use a copy already on this PC, or fetch
                            an open-source build and put it next to the copy)
  --repo owner/name         Record where this package came from, so a later
  --url <url>               msoa update can find a newer one. Nothing is
                            downloaded or looked up: it is a note in the
                            report, and msoa history reads that report as
                            before

A translated .exe lands in its own folder with four files:

  <name>.exe          the patched copy
  <name>.msoa.cmd     a launcher that sets __COMPAT_LAYER and starts the copy
  <name>.msoa-orig    the original bytes, so msoa revert can undo everything
  <name>.msoa.json    what changed, with the values before and after

An MSIX package is unpacked, its manifest lowered, and its stale
AppxBlockMap.xml and AppxSignature.p7x dropped: the signature cannot survive an
edit. Install the result with Add-AppxPackage -Register (developer mode) or sign
it again with a certificate you own.
'@
      return 0
    }
    '^(run)$' {
      Write-MsoaLine @'
msoa run <app.exe> [--layer NAME] [--wait] [-- <arguments>]

Starts an app with the compatibility layer it expects, without writing anything:
the layer is passed to that one process as __COMPAT_LAYER, so there is no
registry entry and nothing to clean up afterwards.

Without --layer, msoa run reads the PE header and picks the layer an app linked
for that Windows usually wants (Windows 7 binary -> WIN7RTM, and so on).

Options:
  --layer <NAME|auto>   The layer to apply; "auto" is the default
  --no-layer            Start the app as Windows would, with no lie at all
  --wait                Wait for the app to exit and return its exit code
  -- <arguments>        Everything after -- goes to the app

A layer can only make an app see an OLDER Windows: the shim engine has no way to
report a newer one. An app that insists on a newer Windows than this PC has is
not something a layer can fix, and MSoA says so instead of pretending.
'@
      return 0
    }
    '^(layer|unlayer|layers)$' {
      Write-MsoaLine @'
msoa layer <app.exe> --layer <NAME> [--layer <NAME> ...]
msoa unlayer <app.exe>
msoa unlayer --all
msoa layer --list

Records the per-user compatibility layer Windows keeps here:

  HKCU\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers

The value name is the full path of the executable and the data looks like
"~ WIN7RTM". It applies when the app starts, needs no administrator, and
deleting the value undoes it completely: this is what "Run this program in
compatibility mode for Windows 7" writes.

Use it for an app that refuses the Windows it is running on. For one launch
without any registry write, use: msoa run <app.exe> --layer NAME

Layers MSoA knows (msoa layers prints the table):
  WINXPSP3     the app sees Windows XP SP3 (5.1.2600)
  WINVISTARTM  Windows Vista (6.0.6000)
  WIN7RTM      Windows 7 (6.1.7600)
  WIN8RTM      Windows 8 (6.2.9200)
  WIN81RTM     Windows 8.1 (6.3.9600)
  WIN10RTM     Windows 10, first release (10.0.10240)
  RUNASINVOKER ignore a requested elevation
  HIGHDPIAWARE let Windows scale the window instead of the app
'@
      return 0
    }
    '^(shim|revert-shim)$' {
      Write-MsoaLine @'
msoa shim <app.exe> [--dry-run] [--emit-source DIR]
msoa revert-shim <app.exe|folder>

When an app imports a DLL this PC does not have, Windows stops it before
main(): "The code execution cannot proceed because <DLL> was not found". No
compatibility layer fixes that, because the file really is not there.

shim writes a stand-in DLL next to the executable, exporting every function the
app imports from it, each one returning zero. The Windows loader searches the
app's own folder first, so the stub is found and the app starts: the code paths
that never touch the missing DLL work, the ones that do get NULL.

No compiler is needed: the stub is a PE file MSoA writes itself, which is why
this works on Windows XP SP3 and a stock Windows 7 as well. After writing, shim
reads every stub back and checks it exports what the app asks for; it says so
when one does not.

Every stubbed DLL and function is printed and recorded in <app>.msoa-shim and
<app>.msoa-shim.json. This is not a backport: the DLL does not exist on this PC,
so a feature that needs it stays broken.

Options:
  --dry-run, -n          List what would be stubbed, write nothing
  --emit-source DIR      Also write what a toolchain needs to rebuild each stub:
                         <library>.def (LIBRARY, then EXPORTS with one
                         "name @ordinal" line per export), index.tsv (library,
                         definition file, symbol count) and a README.txt. MSoA
                         needs none of it - it writes the stub PE itself and
                         uses no compiler - and revert-shim leaves DIR alone

Limits worth knowing:
  * a stub answers zero, not an implementation
  * on 32-bit x86 a stdcall import also expects the callee to pop its arguments,
    which a stub cannot know. 64-bit code passes them in registers, so x64 and
    arm64 stubs are the ones to rely on
  * a real DLL already in the folder is never overwritten

revert-shim deletes the stubs and both records. It only removes files the record
names, so a DLL someone put there by hand is left alone.
'@
      return 0
    }
    '^(compat|plan)$' {
      Write-MsoaLine @'
msoa compat <app.exe|package.msix> [--json]

The step between scan and translate: what would make this app run here, item by
item, and the command that does it.

It reads the file once and classifies everything:

  the declared minimum   AppxManifest TargetDeviceFamily MinVersion, which
                         Windows enforces at install time
  the architecture       x64, x86, arm64 — and whether Windows emulates it
  the imported DLLs      present, an API set, or missing (a runtime to install)
  the manifest           elevation, maxversiontested, claimed supportedOS
  the compatibility      the layer an app of this vintage usually wants
  layer

With that it prints a verdict:

  ready                 Windows accepts it as it is
  translatable          the package asks for a newer Windows than this PC
  missing-dependencies  a DLL the loader needs is not there
  blocked               no code for this CPU; nothing can fix that
  no-declared-gate      an unpackaged .exe: it decides at runtime, so the
                        compatibility layer is the answer

Options:
  --json                Print the plan as schema-1 JSON and nothing else, for
                        scripts, wrappers and bug reports

The JSON carries the same fields as the macOS side: schema, generator, app,
name, host, requires, gate, architectures, architecture, manifest, pe,
frameworks, libraries, compatibility, verdict, plan and the suggested command.
'@
      return 0
    }
    '^(online|net|status)$' {
      Write-MsoaLine @'
msoa online [--json] [--strict] [--timeout <s>]

Tells you whether MSoA can reach what it talks to, instead of leaving you to
guess from a failed update:

  * GitHub's release API, used by msoa self-update
  * the Windows build table, used to name a build
  * the CDN mirror of that table

Nothing is downloaded, installed or changed: this is a report. It prints the
HTTP status and the time each endpoint took, and names the mirror when a request
was served by one.

Options:
  --json                schema-1 JSON instead of prose, for scripts
  --strict              exit 1 when an endpoint failed
  --timeout <s>         per-request timeout (default 30)

Environment:
  MSOA_OFFLINE=1        report offline mode instead of making a request
  MSOA_GITHUB_TOKEN     authenticated GitHub requests, so a shared IP does not
                        hit the anonymous 60 requests/hour limit; the token is
                        never printed or written down
  MSOA_MIRROR=off       never fall back to cdn.jsdelivr.net
  MSOA_NET_TIMEOUT      per-request timeout (default 30)
  MSOA_NET_RETRIES      retries after a transient failure (default 2)
  MSOA_CACHE_TTL        how long a cached answer stays fresh (default 300)

Every request shares one layer: retries with a timeout, a real User-Agent, an
optional GitHub token, the mirror, a conditional cache and the offline switch.
'@
      return 0
    }
    '^(self-update|selfupdate)$' {
      Write-MsoaLine @'
msoa self-update [--dry-run]

Installs the newest published GitHub release of MSoA.

MSoA carries no version number of its own: install.ps1 writes the release tag it
installed to <prefix>\share\msoa\VERSION and msoa version reads it. A plain git
checkout has no tag, so it reports "dev". The number is set by the release, not
by the code.

self-update asks GitHub for releases/latest, compares that tag with the
installed one and reinstalls through the same install.ps1, so the scripts, the
data table and VERSION stay in step. When the repository has no release yet it
falls back to the main branch and says so.

Options:
  --dry-run, -n         Show which release would be installed, change nothing
'@
      return 0
    }
    '^(convert)$' {
      Write-MsoaLine @'
msoa convert <input> -e <zip|iso|dmg|exe|app> [options]

Carries the bytes from one container to another so an artifact built on one
OS opens on the other. Transport only: nothing is patched, lowered or
signed (that is what translate does).

The payload always travels as a zip. A .dmg from here is ISO9660 content
with a .dmg extension, which mounts on a Mac. A .exe from a non-Windows host
is a valid PE32 stub with the payload appended as a zip overlay: unzip it,
or run msoa convert app.exe -e zip to get the payload back.

The wrappers are built to look native on the target system. A payload that
already is a macOS .app is carried as that .app. Anything else becomes a real
.app bundle when -e app asks for one — Info.plist, PkgInfo, an .icns icon and
a launcher that expands the payload and opens it with Launch Services. A
payload that already is a single Windows .exe is carried unchanged instead of
being hidden behind a stub, so it runs natively.

Options:
  -e, --to, --ext, --format <ext>  Target container: zip, iso, dmg, exe, app
  --output, -o <dir>      Where to write the result
  --force, -f             Replace an existing output
  --dry-run, -n           Show what would happen, write nothing

Examples:
  msoa convert MyApp.app -e dmg       # mountable on a Mac, built anywhere
  msoa convert setup.exe -e zip       # the payload back out
  msoa convert setup.exe -e app       # a native macOS bundle around it
'@
      return 0
    }
    '^(scan)$' {
      Write-MsoaLine @'
msoa scan <app.exe|package.msix>

Reports whether an app can run here, and changes nothing. Prints the host, the
app, the declared minimum, the architecture, the manifest, the DLLs the loader
would need, a verdict and the command that would do something about it.

Exit codes: 0 when the input was read, 1 when it was not.
'@
      return 0
    }
    '^(update|upgrade)$' {
      Write-MsoaLine @'
  msoa update <app|name> [--check] [--repo owner/name] [--url <url>]
              [--asset <text>] [--dry-run]

Gets a newer build of an app you already translated, and translates it for this
PC the same way as before.

On macOS MSoA reads the app's own Sparkle feed. Windows apps do not publish a
feed, and MSoA does not guess where a download lives: the source is either given
to this command or recorded when the package was translated.

Where the new package comes from, in this order:

  1. --repo owner/name   the newest GitHub release of that repository, through
                         releases/latest
  2. the origin a previous translation recorded in its report: msoa translate
     <package> --repo owner/name (or --url <url>) writes one origin line, and
     msoa history still reads that report as it always did
  3. --url <url>         one file you point at

With none of the three the command says so and stops: download it yourself, then
msoa install <file>.

<app|name> is a path (.exe, .msix, .appx, or a folder holding one) or the name of
an app already translated, looked up among the inputs msoa history lists. An
ambiguous name lists the candidates and changes nothing.

Options:
  --check                 Compare and report only: no download, nothing written
  --repo owner/name       Take the newest GitHub release of that repository
  --url <url>             Download this file
  --asset <text>          Choose among the release's assets by name substring
  --dry-run, -n           Print the plan, the destination and the command that
                          would run; download and write nothing

The version it compares is the one Windows reads: FileVersion (or
ProductVersion) from an .exe, Identity Version from an MSIX. The asset is the
first whose name ends in .exe, .msix, .msixbundle, .appx or .zip, preferring the
kind of package the app itself is, this machine's architecture when a name says
one, and an .msix/.appx over a .zip; a .pdb never counts. A .zip is unpacked and
the package inside it is used. When nothing fits, the assets are listed and
nothing is downloaded.

What happens when there is a newer one:

  .exe    downloaded, checked against the size the release publishes, translated
          into a scratch folder, and only then put in place of the old copy. The
          old file is kept beside it as <name>.msoa-old. If the translation
          fails, the old copy stays exactly where it was and the command exits 1.

  .msix   translated into a folder and handed back: nothing is registered.
  .appx   Registering a modified package needs developer mode or a certificate
          you own, so the command prints the path and the exact
          msoa install "<path>" --force to run.

The destination is the folder of the previous translation when its report says
so, otherwise translate's default output.

  msoa update MyApp                           # uses the recorded origin
  msoa update MyApp --check
  msoa update MyApp --repo Ciao22/MyApp --asset x64
  msoa update MyApp --url https://example.com/MyApp-2.0.exe
'@
      return 0
    }
    '^(update-all|upgrade-all)$' {
      Write-MsoaLine @'
  msoa update-all [--check] [--dry-run]

The Windows counterpart of the macOS command: walk everything MSoA translated
and update what it can. There is no registry file on this side, so the list is
the reports `msoa history` reads: one entry per app, the newest report for each.

An app counts once. A report whose copy is gone is skipped, not an error. An app
whose translation recorded no origin is listed as `no origin` and left alone:
the command does not guess where a package is downloaded from. Give it one with
`msoa translate <file> --repo owner/name` (or --url <url>).

Every app with an origin goes through exactly the steps of `msoa update`: the
newest release, the version comparison, the asset choice, and the same .exe swap
(previous copy kept as <name>.msoa-old) or package handover. A failure is
recorded with its reason and the walk goes on: nothing stops halfway and nothing
is registered silently.

Options:
  --check       Compare and report only: no download, no write. Prints a table
                of app, current -> remote and what each one came to
  --dry-run     The same table, plus the folder and the command it would use

The summary always closes the run: updated, up-to-date, failed, skipped and no
origin. The exit code is 1 when an app failed, 0 otherwise; a skipped app and an
app without an origin are reported, not failed.

  msoa update-all --check
  msoa update-all --dry-run
  msoa update-all
'@
      return 0
    }
    '^(sysupdate|sys-update)$' {
      Write-MsoaLine @'
  msoa sysupdate [--dry-run] [--source <url|file>] [--force]

Refreshes the table that turns a Windows build number into a release name and
whether it is Windows 10 or 11 — data/win-builds.tsv, next to the installed
MSoA.

That table is the whole of what this command updates on Windows. On macOS the
same command also adapts framework packs; here there are no packs to repatch,
because the DLLs MSoA replaces are copied next to the app that needs them.
Nothing else on the PC is touched: no registry, no installed app, no DLL.

What it does:

  1. download (or read) the new table and validate every line: three TAB
     separated columns, a positive build number and a family of 10 or 11
  2. compare it with the table on disk and print the added, removed and
     changed rows
  3. keep the old file as win-builds.tsv.msoa-orig, once: a later run does not
     overwrite the backup with an already updated table
  4. write the new table

A table that does not parse, an empty one, a failed download or one with fewer
rows than the local table are all errors: the file on disk is left alone.

Options:
  --dry-run, -n           Download, validate and print the changes, write nothing
  --source <url|file>     Read the table from somewhere else (a mirror, a file)
  --force                 Accept a table with fewer rows than the one on disk

  MSOA_OFFLINE=1          Report that nothing can be downloaded, exit 1, change
                          nothing

Exit codes: 0 when the table is current or was updated, 1 when it was not.
'@
      return 0
    }
    '^(libraries|library)$' {
      Write-MsoaLine @'
  msoa libraries

Where `msoa translate` looks for a DLL this PC does not have, in the order it
looks, before it downloads anything:

  1. every folder in MSOA_LIBRARY_PATH, separated by ;
  2. the pack folder, MSOA_LIBRARY_PACK (default: <state>\frameworks)

For each one the command prints the path, whether it is there and how many .dll
files it holds (two folder levels deep, so a big tree cannot stall it). A folder
that is not there comes with the line that creates it.

A copy found in one of them wins over a download: the file is copied next to the
translated .exe, where the Windows loader looks first, and nothing is fetched.
Only when no folder has it does `translate` look at open-source releases.

  set MSOA_LIBRARY_PATH=C:\path             one folder, for this session
  set MSOA_LIBRARY_PATH=C:\one;D:\two        several, in that order
  msoa translate <app> --no-fetch            download nothing at all

Exit code: always 0, missing folders included.
'@
      return 0
    }
    '^(plugins|plugin)$' {
      Write-MsoaLine @'
  msoa plugins [check]

The steps a translation runs that MSoA did not write.

A plugin is one line in %APPDATA%\MSoA\plugins.tsv, or in the file
$env:MSOA_PLUGIN_FILE names:

  name<TAB>stage<TAB>command

Blank lines, and lines that start with #, are skipped. One stage exists today:

  post-translate   runs on the translated copy as soon as it has been written,
                   before the launcher and the record, so a step can change the
                   payload and what MSoA writes about the copy still describes
                   what it shipped

The command runs through cmd.exe /c with the working directory set to the parent
of the translated copy, and these variables in the environment:

  MSOA_PLUGIN_NAME    the name from the first column
  MSOA_PLUGIN_STAGE   post-translate
  MSOA_PLUGIN_APP     the translated folder (the package folder for an MSIX)
  MSOA_PLUGIN_INPUT   the input you gave
  MSOA_PLUGIN_ROOT    MSoA's own directory

MSOA_PLUGIN_TIMEOUT is how many seconds a plugin gets; 60 by default, and a
value that is not a number also means 60.

A plugin that fails or overruns is a warning, never a failure: the translation
is already on disk and `msoa translate` still exits 0. --dry-run runs nothing.

  msoa plugins          what would run, and where the file lives
  msoa plugins check    every problem in the file, with its line number
'@
      return 0
    }
    '^(inspect)$' {
      Write-MsoaLine @'
msoa inspect <app.exe|package.msix>

The full report: PE header, every imported DLL and whether it is present, the
application manifest (elevation, tested version, claimed supportedOS), and for a
package its identity, device family, minimum version and framework dependencies.
'@
      return 0
    }
  }

  Write-MsoaLine @'
msoa - More Support of Apps (Windows)

Run an app built for a different Windows on the Windows you actually have.

Usage:
  msoa <command> [options]

Commands:
  detect                    This PC's Windows version, build, release and CPU
  hardware                  CPU, memory and what MSoA detected
  doctor                    Check that everything MSoA needs is present
  libraries                 Where a replacement DLL is looked for before it
                            is downloaded
  scan <app>                Report whether an app can run here, change nothing
  inspect <app>             Full report: header, imports, manifest, package
  compat <app>              What it would take to run here, and the command
                            that does it (--json for scripts)
  translate <app>           Produce a copy Windows accepts on this PC
  convert <input> -e <ext>  Carry bytes to another container (zip, iso, dmg,
                            exe, app) on any host; patches nothing
  install <app>             Translate, register the result (MSIX) and put an
                            icon on the Desktop
  run <app>                 Start it with the compatibility layer it expects
  layer <app> --layer N     Record a per-user compatibility layer (HKCU)
  unlayer <app>             Remove it again (--all removes every entry)
  layers                    The layers Windows offers, and what they report
  shim <app>                Stub the DLLs this PC does not have so the app
                            starts (those functions then return zero)
  revert-shim <app>         Delete the stubs and their records again
  revert <folder>           Undo a translation from its .msoa-orig backup
  history                   Past translations and what they changed
  plugins                   Third-party steps that run on a translation
                            (msoa plugins check validates the file)
  online                    Check the network MSoA uses: GitHub, the table,
                            the mirror
  self-update               Install the latest GitHub release
  sysupdate                 Refresh the build table Windows is named by
                            (the table only: there are no packs here)
  update <app|name>         Translate a newer build of an app you translated;
                            the source is --repo/--url or the origin that
                            translation recorded
  update-all                The same for every app msoa history lists, one by
                            one, with a summary (--check, --dry-run)
  version                   Print the MSoA version
  uninstall [--purge]       Remove MSoA from this user
  help [command]            This text

translate options:
  --target <build|version>  Gate the app at this Windows (default: this PC)
  --output, -o <dir>        Where to write the result
  --as-invoker              Run as the current user instead of demanding admin
  --manifest-os <name>      Rewrite supportedOS: vista, win7, win8, win81, win10
  --no-pe                   Leave the PE header alone
  --layer <NAME|auto>       Record a compatibility layer for the copy
  --replace                 Delete the original once the copy verifies
  --force, -f               Replace an existing output
  --dry-run, -n             Show what would happen, write nothing
  --strict                  Exit 1 when a check after writing does not hold
  --fetch / --no-fetch      When a DLL is missing, use a copy already on this
                            PC or fetch an open-source build and put it next
                            to the copy (--no-fetch keeps the whole run offline)
  --shim                    When a DLL is still missing after that, write a
                            stub for it beside the copy so the app starts
  --repo owner/name         Record where this package came from (nothing is
  --url <url>               downloaded), so msoa update can find a newer one
  --desktop / --no-desktop  Put a shortcut named "<App> (MSoA).lnk" on the
                            Desktop, using the app's own icon (install only)

convert options:
  -e, --to, --ext, --format <ext>  Target container: zip, iso, dmg, exe, app
  --output, -o <dir>        Where to write the result
  --force, -f               Replace an existing output
  --dry-run, -n             Show what would happen, write nothing

Examples:
  msoa install ~\Downloads\SomeApp.msix     # usually the only one you need
  msoa scan ~\Downloads\SomeApp.msix        # can this PC install it?
  msoa compat ~\Downloads\SomeApp.msix      # the plan, before changing anything
  msoa translate ~\Downloads\SomeApp.msix --target 19045
  msoa run "C:\Apps\Old\setup.exe"          # the layer the binary expects
  msoa layer "C:\Apps\Old\setup.exe" --layer WIN7RTM
  msoa compat "C:\Program Files\App\app.exe" --json
  msoa online                               # can MSoA reach GitHub at all?

What this tool is, and is not:

  * a package gate (MSIX MinVersion) is real and MSoA can lower it
  * an unpackaged .exe declares no minimum Windows; it decides at runtime, and
    a compatibility layer is what makes it see the Windows it expects
  * a layer can only report an OLDER Windows. No supported Windows mechanism
    makes an app believe it runs on a newer one, and MSoA will not claim it does
  * a missing DLL can be stood in for (msoa shim), but a stub answers zero: the
    app starts, the feature that needs that DLL does not work
  * translation changes the app, never the operating system: no admin, no
    system files, and every change is undoable with msoa revert
  * it runs on the Windows PowerShell the machine already has: 2.0 on Windows
    XP SP3 and a stock Windows 7, 3.0 on 8, 4.0 on 8.1, 5.1 on 10 and 11, and 7
    when it is installed. msoa doctor names the JSON, HTTP and zip backend each
    of those got
'@
  return 0
}

# ---------------------------------------------------------------------------
# detect / hardware / doctor
# ---------------------------------------------------------------------------

function Invoke-MsoaDetect {
  param([string[]]$Arguments = @())
  $info = Get-MsoaHostInfo
  Write-MsoaHeading 'MSoA detect'
  Write-MsoaField 'os' ('{0} {1}' -f $info.Product, $(if ($info.Release) { $info.Release } else { '' }))
  Write-MsoaField 'version' $info.Version
  Write-MsoaField 'build' $info.Build
  if ($info.Ubr -gt 0) { Write-MsoaField 'update' ('KB build revision {0}' -f $info.Ubr) }
  Write-MsoaField 'release' (Get-MsoaBuildLabel $info.Build)
  Write-MsoaField 'arch' $info.Arch
  Write-MsoaField 'server' $info.IsServer
  Write-MsoaField 'powershell' $PSVersionTable.PSVersion.ToString()
  if ($script:MsoaIsWindows) {
    $elevated = 'no (standard user)'
    try {
      $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
      $principal = New-Object System.Security.Principal.WindowsPrincipal($identity)
      if ($principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) {
        $elevated = 'yes (elevated)'
      }
    }
    catch { }
    Write-MsoaField 'elevated' $elevated
  }
  else {
    Write-MsoaField 'host' 'not Windows (development host)'
  }
  Write-MsoaField 'output dir' $script:MsoaDefaultOutput
  Write-MsoaField 'state dir' $script:MsoaStateDir
  return 0
}

function Invoke-MsoaHardware {
  param([string[]]$Arguments = @())
  Write-MsoaHeading 'MSoA hardware'
  $info = Get-MsoaHostInfo
  Write-MsoaField 'arch' ('{0} ({1})' -f $info.Arch, $info.ArchRaw)

  $cpu = ''
  $cores = 0
  $logical = [Environment]::ProcessorCount
  $memory = 0
  if ($script:MsoaIsWindows) {
    try {
      $processor = Get-MsoaWmiObject -ClassName 'Win32_Processor'
      if ($processor) {
        $cpu = $processor.Name
        $cores = [int]$processor.NumberOfCores
      }
      $computer = Get-MsoaWmiObject -ClassName 'Win32_ComputerSystem'
      if ($computer) { $memory = [double]$computer.TotalPhysicalMemory }
    }
    catch {
      # CIM is not always available (Server Core, a locked-down policy).
    }
  }
  if (-not $cpu) { $cpu = 'unknown' }
  Write-MsoaField 'cpu' $cpu
  if ($cores -gt 0) { Write-MsoaField 'cores' ('{0} ({1} logical)' -f $cores, $logical) }
  else { Write-MsoaField 'cores' ('{0} logical' -f $logical) }
  if ($memory -gt 0) {
    Write-MsoaField 'memory' ('{0:N1} GB' -f ($memory / 1GB))
  }

  Write-MsoaStep 'tuning for this PC'
  Write-MsoaLine ('  - MSIX packages are gated at build {0} ({1})' -f $info.Build, (Get-MsoaBuildLabel $info.Build))
  if ($info.Arch -eq 'arm64') {
    Write-MsoaLine '  - x64 and x86 binaries run under the Windows emulator; arm64 binaries run natively'
  }
  if ($info.Arch -eq 'x64') {
    Write-MsoaLine '  - x86 binaries run under WOW64; arm64 binaries cannot run here'
  }
  Write-MsoaLine ('  - compatibility layers target builds up to {0}' -f $info.Build)
  return 0
}

function Invoke-MsoaDoctor {
  param([string[]]$Arguments = @())

  $missing = 0
  Write-MsoaHeading 'MSoA doctor'
  Write-MsoaField 'msoa' $script:MsoaVersion
  if ($script:MsoaVersion -eq 'dev') {
    Write-MsoaNote 'no release tag installed (msoa self-update installs the latest release)'
  }
  Write-MsoaField 'root' $script:MsoaRoot
  Write-MsoaField 'host' (Get-MsoaHostDescription)
  Write-MsoaField 'powershell' $PSVersionTable.PSVersion.ToString()
  Write-MsoaField 'json' (Get-MsoaJsonBackend)
  Write-MsoaField 'http' (Get-MsoaHttpBackend)
  Write-MsoaField 'archives' (Get-MsoaArchiveBackend)

  Write-MsoaStep 'required'
  if ($PSVersionTable.PSVersion.Major -ge 2) {
    Write-MsoaOk ('PowerShell {0}' -f $PSVersionTable.PSVersion.ToString())
  }
  else {
    Write-MsoaWarn 'PowerShell 2.0 or newer is required (Windows XP SP3 and everything after it)'
    $missing++
  }
  if ($script:MsoaIsWindows) {
    Write-MsoaOk 'Windows'
  }
  elseif (Test-MsoaAllowedUnsupported) {
    Write-MsoaNote 'not Windows, but MSOA_ALLOW_UNSUPPORTED=1 is set (development)'
  }
  else {
    Write-MsoaWarn 'not a Windows host: MSOA_ALLOW_UNSUPPORTED=1 is the only way to run here'
    $missing++
  }
  $system = Get-MsoaSystemDirectory
  if ($system -and (Test-Path -LiteralPath $system)) {
    Write-MsoaOk ('system directory: {0}' -f $system)
  }
  else {
    Write-MsoaWarn 'no system directory: the DLL check cannot tell present from missing'
    $missing++
  }

  Write-MsoaStep 'optional'
  foreach ($tool in @('makeappx', 'signtool')) {
    if (Test-MsoaCommand $tool) { Write-MsoaOk $tool }
    else { Write-MsoaNote ('{0} not found ({1})' -f $tool, $(if ($tool -eq 'makeappx') { 'repacking an MSIX' } else { 're-signing an MSIX' })) }
  }
  if (Test-MsoaCommand 'Add-AppxPackage') { Write-MsoaOk 'Add-AppxPackage' }
  else { Write-MsoaNote 'Add-AppxPackage not available (installing an MSIX)' }
  Write-MsoaNote 'the shim needs no compiler: the stub PE is written byte by byte'

  Write-MsoaStep 'compatibility layers'
  $store = Read-MsoaLayerStore
  if ($script:MsoaLayerStoreOverride) {
    Write-MsoaField 'store' ('{0} (MSOA_LAYER_STORE)' -f $script:MsoaLayerStoreOverride)
  }
  else {
    Write-MsoaField 'store' ('HKCU\{0}' -f (Get-MsoaLayerRegistryPath))
  }
  Write-MsoaField 'entries' $store.Count

  Write-MsoaStep 'network'
  Write-MsoaField 'state' (Get-MsoaNetState)
  Write-MsoaField 'user agent' (Get-MsoaNetUserAgent)
  if (Get-MsoaNetToken) {
    Write-MsoaNote 'GitHub token is set: API requests are authenticated'
  }
  else {
    Write-MsoaNote 'no GitHub token: api.github.com allows 60 requests/hour anonymously'
  }
  Write-MsoaNote 'check every endpoint with:  msoa online'

  Write-MsoaStep 'paths'
  Write-MsoaNote ('translated apps live in {0}' -f $script:MsoaDefaultOutput)
  Write-MsoaNote ('reports live in {0}' -f (Join-Path $script:MsoaStateDir 'reports'))
  Write-MsoaNote ('the build table lives in {0}' -f $script:MsoaDataDir)

  if ($missing -gt 0) {
    Write-MsoaWarn ('{0} required item(s) missing' -f $missing)
    return 1
  }
  Write-MsoaOk 'MSoA is ready'
  return 0
}

# ---------------------------------------------------------------------------
# layers
# ---------------------------------------------------------------------------

function Invoke-MsoaLayers {
  param([string[]]$Arguments = @())
  Write-MsoaHeading 'MSoA layers'
  Write-MsoaLine '  Windows records one compatibility layer string per executable in'
  Write-MsoaLine ('  HKCU\{0}' -f (Get-MsoaLayerRegistryPath))
  Write-MsoaLine '  and applies it when the app starts. A layer can only report an'
  Write-MsoaLine '  OLDER Windows than the one running.'
  Write-MsoaLine ''
  foreach ($layer in (Get-MsoaLayerTable)) {
    if ($layer.Reports) {
      Write-MsoaLine ('  {0,-32} {1,-12} {2}' -f $layer.Name, $layer.Reports, $layer.Note)
    }
    else {
      Write-MsoaLine ('  {0,-32} {1,-12} {2}' -f $layer.Name, '-', $layer.Note)
    }
  }
  Write-MsoaLine ''
  Write-MsoaLine '  Apply one to a single launch:  msoa run <app.exe> --layer WIN7RTM'
  Write-MsoaLine '  Record one for every launch:    msoa layer <app.exe> --layer WIN7RTM'
  return 0
}

function Invoke-MsoaLayer {
  param([string[]]$Arguments = @())

  $parsed = Get-MsoaParseOptions -Arguments $Arguments -ValueOptions @('--layer', '--layers') -FlagOptions @('--list', '--remove')

  if (Test-MsoaOption $parsed.Options '--list' -or $parsed.Positional.Count -eq 0) {
    $entries = Get-MsoaLayerEntries
    Write-MsoaHeading 'MSoA layer'
    if ($entries.Count -eq 0) {
      Write-MsoaLine '  no compatibility layer recorded for this user'
      return 0
    }
    foreach ($entry in $entries) {
      Write-MsoaLine ('  {0}' -f $entry.Path)
      Write-MsoaLine ('    {0}' -f $entry.Value)
    }
    return 0
  }

  $path = Resolve-MsoaPath $parsed.Positional[0]
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Stop-Msoa ("cannot find {0}" -f $parsed.Positional[0]) }

  if (Test-MsoaOption $parsed.Options '--remove') {
    if (Remove-MsoaLayer -Path $path) {
      Write-MsoaOk ('removed the layer for {0}' -f $path)
      return 0
    }
    Write-MsoaWarn ('no layer recorded for {0}' -f $path)
    return 1
  }

  $layers = @()
  $single = Get-MsoaOption $parsed.Options '--layer'
  $many = Get-MsoaOption $parsed.Options '--layers'
  if ($single) { $layers += @($single -split '[,\s]+' | Where-Object { $_ }) }
  if ($many) { $layers += @($many -split '[,\s]+' | Where-Object { $_ }) }
  if ($layers.Count -eq 0) {
    Stop-Msoa 'layer needs --layer NAME (see: msoa layers)'
  }

  $value = Set-MsoaLayer -Path $path -Layers $layers
  Write-MsoaOk ('{0}' -f $path)
  Write-MsoaField 'layer' $value
  foreach ($name in $layers) {
    $reports = Get-MsoaLayerReports $name
    if ($reports) { Write-MsoaNote ('the app will see Windows {0}' -f $reports) }
    elseif (-not (Test-MsoaLayerName $name)) {
      Write-MsoaNote ('{0} is not a layer MSoA knows; Windows only applies the ones it ships' -f $name)
    }
  }
  Write-MsoaLine ''
  Write-MsoaLine ('  remove it with: msoa unlayer {0}' -f (Quote-MsoaArg $path))
  return 0
}

function Invoke-MsoaUnlayer {
  param([string[]]$Arguments = @())

  $parsed = Get-MsoaParseOptions -Arguments $Arguments -FlagOptions @('--all', '--list')
  if (Test-MsoaOption $parsed.Options '--list') { return (Invoke-MsoaLayer -Arguments @('--list')) }

  if (Test-MsoaOption $parsed.Options '--all') {
    $count = Remove-MsoaAllLayers
    Write-MsoaOk ('removed {0} layer entr{1}' -f $count, $(if ($count -eq 1) { 'y' } else { 'ies' }))
    return 0
  }

  if ($parsed.Positional.Count -eq 0) { Stop-Msoa 'usage: msoa unlayer <app.exe> | msoa unlayer --all' }
  $path = Resolve-MsoaPath $parsed.Positional[0]
  if (Remove-MsoaLayer -Path $path) {
    Write-MsoaOk ('removed the layer for {0}' -f $path)
    return 0
  }
  Write-MsoaWarn ('no layer recorded for {0}' -f $path)
  return 1
}

# ---------------------------------------------------------------------------
# uninstall
# ---------------------------------------------------------------------------

function Invoke-MsoaUninstall {
  param([string[]]$Arguments = @())

  $purge = $false
  foreach ($argument in $Arguments) {
    if ($argument -eq '--purge') { $purge = $true; continue }
    if ($argument -match '^-') { Stop-Msoa ("uninstall: unknown option: {0}" -f $argument) }
    Stop-Msoa 'uninstall takes no arguments'
  }

  $normalized = $script:MsoaRoot -replace '\\', '/'
  if ($normalized -notmatch '/share/msoa$') {
    Stop-Msoa ('refusing to uninstall: this is a source checkout, not an installation ({0})' -f $script:MsoaRoot)
  }

  $prefix = Split-Path -Parent (Split-Path -Parent $script:MsoaRoot)
  $shim = Join-Path (Join-Path $prefix 'bin') 'msoa.cmd'
  Write-MsoaLine ('Removing {0}' -f $script:MsoaRoot)
  try {
    Remove-Item -LiteralPath $script:MsoaRoot -Recurse -Force -ErrorAction Stop
  }
  catch {
    Stop-Msoa ('could not remove {0}: {1}' -f $script:MsoaRoot, $_.Exception.Message)
  }
  if (Test-Path -LiteralPath $shim) {
    Remove-Item -LiteralPath $shim -Force -ErrorAction SilentlyContinue
  }

  if ($purge) {
    if (Test-Path -LiteralPath $script:MsoaStateDir) {
      Remove-Item -LiteralPath $script:MsoaStateDir -Recurse -Force -ErrorAction SilentlyContinue
      Write-MsoaLine ('Removed {0}' -f $script:MsoaStateDir)
    }
  }
  else {
    Write-MsoaLine ('Kept {0} (use --purge to remove it)' -f $script:MsoaStateDir)
  }
  Write-MsoaLine 'MSoA uninstalled.'
  return 0
}

# ---------------------------------------------------------------------------
# dispatch
# ---------------------------------------------------------------------------

function Invoke-MsoaMain {
  param([string[]]$Arguments = @())

  $command = 'help'
  if ($Arguments.Count -gt 0) { $command = $Arguments[0] }
  $rest = @()
  if ($Arguments.Count -gt 1) {
    $rest = @($Arguments[1..($Arguments.Count - 1)])
  }

  # "msoa SomeApp.msix --json" means "msoa compat SomeApp.msix --json".
  $aliases = @{
    'scan'      = 'scan'
    'inspect'   = 'inspect'
    'compat'    = 'compat'
    'plan'      = 'compat'
    'translate' = 'translate'
    'patch'     = 'translate'
    'convert'   = 'convert'
    'install'   = 'install'
    'run'       = 'run'
    'layer'     = 'layer'
    'unlayer'   = 'unlayer'
    'layers'    = 'layers'
    'shim'      = 'shim'
    'revert-shim' = 'revert-shim'
    'unshim'    = 'revert-shim'
    'revert'    = 'revert'
    'history'   = 'history'
    'plugins'   = 'plugins'
    'libraries' = 'libraries'
    'sysupdate'  = 'sysupdate'
    'sys-update' = 'sysupdate'
    'update'     = 'update'
    'upgrade'    = 'update'
    'update-all'  = 'update-all'
    'upgrade-all' = 'update-all'
    'online'    = 'online'
    'net'       = 'online'
    'status'    = 'online'
    'detect'    = 'detect'
    'hardware'  = 'hardware'
    'hw'        = 'hardware'
    'doctor'    = 'doctor'
    'self-update' = 'self-update'
    'selfupdate' = 'self-update'
    'uninstall' = 'uninstall'
    'ai'        = 'ai'
    'bench'     = 'bench'
    'optimize'  = 'ai'
    'optimise'  = 'ai'
    'optimizer' = 'ai'
    'opt'       = 'ai'
    'ottimizza' = 'ai'
    'version'   = 'version'
    '--version' = 'version'
    '-V'        = 'version'
    'info'      = 'version'
    'help'      = 'help'
    '--help'    = 'help'
    '-h'        = 'help'
  }

  if (-not $aliases.ContainsKey($command)) {
    if ($command -match '^-') {
      Write-MsoaError ('unknown option: {0}' -f $command)
      [void](Show-MsoaHelp '')
      return 64
    }
    if ($command -match '\.(exe|msix|appx|msixbundle)$' -or (Test-Path -LiteralPath $command)) {
      # A path as the first word: compat is the useful default.
      $rest = @($Arguments)
      $command = 'compat'
    }
    elseif (Test-MsoaAiRequest -Text ($command + ' ' + ($rest -join ' '))) {
      # "msoa compress this folder": the verb is in the sentence, not in
      # front of it, so the optimiser takes the whole command line.
      $rest = @($Arguments)
      $command = 'ai'
    }
    else {
      Write-MsoaError ('unknown command: {0}' -f $command)
      [void](Show-MsoaHelp '')
      return 64
    }
  }
  else {
    $command = $aliases[$command]
  }

  switch ($command) {
    'version' { return (Invoke-MsoaVersion -Arguments $rest) }
    'help' { return (Show-MsoaHelp $(if ($rest.Count -gt 0) { $rest[0] } else { '' })) }
    'detect' { return (Invoke-MsoaDetect -Arguments $rest) }
    'hardware' { return (Invoke-MsoaHardware -Arguments $rest) }
    'doctor' { return (Invoke-MsoaDoctor -Arguments $rest) }
    'scan' { return (Invoke-MsoaScan -Arguments $rest) }
    'inspect' { return (Invoke-MsoaInspect -Arguments $rest) }
    'compat' { return (Invoke-MsoaCompat -Arguments $rest) }
    'translate' { return (Invoke-MsoaTranslate -Arguments $rest) }
    'convert' { return (Invoke-MsoaConvert -Arguments $rest) }
    'install' { return (Invoke-MsoaInstall -Arguments $rest) }
    'run' { return (Invoke-MsoaRun -Arguments $rest) }
    'layer' { return (Invoke-MsoaLayer -Arguments $rest) }
    'unlayer' { return (Invoke-MsoaUnlayer -Arguments $rest) }
    'layers' { return (Invoke-MsoaLayers -Arguments $rest) }
    'shim' { return (Invoke-MsoaShim -Arguments $rest) }
    'revert-shim' { return (Invoke-MsoaRevertShim -Arguments $rest) }
    'revert' { return (Invoke-MsoaRevert -Arguments $rest) }
    'history' { return (Invoke-MsoaHistory -Arguments $rest) }
    'plugins' { return (Invoke-MsoaPlugins -Arguments $rest) }
    'libraries' { return (Invoke-MsoaLibraries -Arguments $rest) }
    'sysupdate' { return (Invoke-MsoaSysUpdate -Arguments $rest) }
    'update' { return (Invoke-MsoaUpdate -Arguments $rest) }
    'update-all' { return (Invoke-MsoaUpdateAll -Arguments $rest) }
    'online' { return (Invoke-MsoaOnline -Arguments $rest) }
    'self-update' { return (Invoke-MsoaSelfUpdate -Arguments $rest) }
    'uninstall' { return (Invoke-MsoaUninstall -Arguments $rest) }
    'ai' { return (Invoke-MsoaAi -Arguments $rest) }
    'bench' { return (Invoke-MsoaBench -Arguments $rest) }
  }
  Write-MsoaError ('unknown command: {0}' -f $command)
  return 64
}
