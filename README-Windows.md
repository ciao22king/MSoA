# MSoA for Windows

How to install, run and use MSoA on Windows. The Windows side covers
**Windows XP SP3 and everything after it** — Vista, 7, 8, 8.1, 10 and 11 — on
x64, x86 and arm64 where the release has them.

What MSoA is, why it exists and what it deliberately does not do are in the
[main README](README.md). The Mac side has its own guide,
[README-macOS.md](README-macOS.md).

It is a PowerShell port of the same idea the macOS tool is built on: change the
app, never the operating system, and say honestly what cannot be fixed.

```powershell
msoa detect
msoa compat  ~\Downloads\SomeApp.msix
msoa install ~\Downloads\SomeApp.msix
```

No administrator, no system files, no VM. The Windows PowerShell the machine
already has is enough — 2.0 on Windows XP SP3 and Windows 7, 3.0 on 8, 4.0 on
8.1, 5.1 on 10 and 11 — and PowerShell 7 is used when it is installed.

## Requirements

- Windows XP SP3 or anything after it: XP, Vista, 7, 8, 8.1, 10, 11. The port is
  32-bit safe, so it runs from the x86 PowerShell XP has as well as the x64 one.
- Windows PowerShell 2.0 or newer — the version each release already carries:

  | Windows | What is there | What it needs |
  | --- | --- | --- |
  | XP SP3 | no PowerShell at all | PowerShell 2.0 (Windows Management Framework) with .NET 2.0/3.5 |
  | Vista | 1.0, or 2.0 after WMF | nothing on Vista SP2 |
  | 7 | 2.0 | nothing; 5.1 through WMF 5.1 is optional and nicer |
  | 8 | 3.0 | nothing |
  | 8.1 | 4.0 | nothing |
  | 10, 11 | 5.1 | nothing; PowerShell 7 is used when it is installed |

  Nothing else: no module, no runtime, no package manager.
- Optional, only for repacking or signing an MSIX: `makeappx` and `signtool`
  from the Windows SDK. Without them `translate` leaves the unpacked package in
  place and tells you how to register or sign it yourself. Registering a package
  is a Windows 10/11 feature; on an older Windows `translate` still unpacks it
  and lowers the manifest, and says where to take it.

No administrator, no system files, no registry writes outside `HKCU`. The
compatibility layers it records live in the current user's own key, and every
change has a command that undoes it.

On the app side the range runs from Windows XP onwards. `msoa layers` starts at
`WINXPSP3` (5.1.2600) and ends at `WIN10RTM`, `--target` takes a build down to
2600 so a PE header can say 5.1 or 6.x again, and an MSIX gate — which only
exists from Windows 10 on — lives between build 10240 and the newest build.

On the host side the commands do not change; what answers them does, and
`msoa doctor` says which:

| Field | On 3.0 and newer | On 2.0 (XP, a stock 7) |
| --- | --- | --- |
| `json` | `cmdlet`: ConvertTo-Json / ConvertFrom-Json | `builtin`: the reader and writer in `win/lib/05-compat.ps1` |
| `http` | `invoke-webrequest` | `webrequest`: System.Net.WebRequest |
| `archives` | `zipfile`: System.IO.Compression (.NET 4.5) | `shell`: Explorer's own zip support, which is how XP reads a package |

The same three backends are inside `install.ps1`, so `irm ... | iex` works on a
machine that only has PowerShell 2.0. `MSOA_LEGACY_COMPAT=1`,
`MSOA_LEGACY_HTTP=1` and `MSOA_LEGACY_ARCHIVE=1` force a fallback on a modern
host, which is how the suite exercises them.

## Install

From a checkout:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

or without a checkout:

```powershell
irm https://raw.githubusercontent.com/ciao22king/MSoA/main/install.ps1 | iex
```

`irm` is the PowerShell 3.0 alias of `Invoke-RestMethod`, so the one-liner is for
PowerShell 3.0 and newer. On the 2.0 that Windows XP SP3 and a stock Windows 7
run, use the checkout form — and on XP it is the only form that can work, because
the download needs TLS 1.2, which XP's .NET does not have. The installer itself
runs on 2.0 and copies files; it does not need any cmdlet the one-liner does.

It installs into `%LOCALAPPDATA%\MSoA` by default and writes:

```
<prefix>\share\msoa\bin\msoa.ps1     the entry point
<prefix>\share\msoa\lib\*.ps1        the commands
<prefix>\share\msoa\data\            the Windows build table and the wrapper icon
<prefix>\share\msoa\VERSION          the release tag this install came from
<prefix>\bin\msoa.cmd                the shim on your PATH
```

`msoa.cmd` runs `pwsh.exe` when it finds one and falls back to
`powershell.exe`, so the same shim works on a clean Windows 10, on a machine with
PowerShell 7 and on Windows XP, where it finds the shell by looking in `System32`
instead of calling `where.exe`.

| Installer option | What it does |
| --- | --- |
| `-Prefix <dir>` | Install somewhere other than `%LOCALAPPDATA%\MSoA` |
| `-Ref <tag>` | Install a release instead of `main` (that tag becomes `msoa version`) |
| `-NoPath` | Do not add `<prefix>\bin` to the *user* `PATH` |
| `-DryRun` | Print what would happen, write nothing |
| `-Force` | Accepted, and unused: a fresh install replaces the previous copy anyway |

`MSOA_PREFIX` and `MSOA_REF` set the same two things for `irm | iex`, where there
is no way to pass parameters.

Then:

```powershell
msoa version
msoa doctor
```

## Quick start

```powershell
# 1. What does this package actually ask for?
msoa scan ~\Downloads\SomeApp.msix

# 2. The plan behind that verdict, and the command that carries it out
msoa compat ~\Downloads\SomeApp.msix

# 3. Translate it for this PC, then register the result
msoa install ~\Downloads\SomeApp.msix

# An unpackaged .exe that refuses this Windows: no file edit can help,
# the compatibility layer can.
msoa run "C:\Apps\Old\setup.exe"
```

`translate` writes to `%LOCALAPPDATA%\MSoA\apps` by default; `--output DIR`
chooses somewhere else. The original file is never modified.

## What a "gate" is on Windows

This is where the Windows story differs from macOS, and where MSoA refuses to
pretend.

| Gate | Real? | What MSoA does |
| --- | --- | --- |
| `AppxManifest.xml` → `TargetDeviceFamily MinVersion` | **Yes.** Windows refuses to install the package below it: "this app requires Windows 11". | `translate` lowers it, and unpacks the package so it can be registered or signed again. |
| `requestedExecutionLevel` in the .exe manifest | **Yes.** `requireAdministrator` means the app will not start without elevation. | `--as-invoker` lowers it to `asInvoker`, so it runs as the current user. |
| `maxversiontested` in the .exe manifest | Weak: informational, and `VerifyVersionInfo` reads it. | `translate` lowers it to the target build. |
| The PE header's OS and subsystem versions | Weak: read by installers, ignored by the loader. | `translate` lowers them to the target Windows. |
| `supportedOS` in the .exe manifest | Weak: what the app *claims* it was built for. | `--manifest-os` rewrites it, so the app sees the older Windows it expects. |
| An unpackaged `.exe` that checks the version at runtime | **It is not declarative.** There is nothing in the file to lower. | `msoa run` and `msoa layer` make it see the Windows it expects. |

The last row is the important one. An `.exe` that greets you with *"this program
requires Windows 11"* decided that while running: it called
`RtlGetVersion`, `VerifyVersionInfo` or `IsWindows11OrGreater`. No edit to the
file changes the answer, because the answer comes from the OS.

What does change it is the compatibility layer Windows already ships. A layer is
stored per executable, in the user's own registry:

```
HKCU\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers
  "C:\Apps\Old\setup.exe" = "~ WIN7RTM"
```

That is exactly what *"Run this program in compatibility mode for Windows 7"*
writes in the Properties dialog. MSoA records it, removes it, or applies it to a
single launch without writing anything at all.

**A layer can only report an OLDER Windows than the one running.** The shim
engine has no supported way to tell an app it is on a newer Windows, and MSoA
does not invent one: an app that insists on Windows 12 on a Windows 10 PC gets an
honest "this cannot be fixed here", not a lie that crashes later.

## Commands

Everything below is typed in a terminal — `msoa.cmd` is on the `PATH` after
`install.ps1` and finds `pwsh.exe` or `powershell.exe` itself.

| Command | What it does |
| --- | --- |
| `msoa detect` | This PC's Windows version, build, release name, architecture, elevation |
| `msoa hardware` | CPU, memory, and how translation is tuned for this PC |
| `msoa doctor` | Check everything MSoA needs, including the layer store and the network |
| `msoa libraries` | Where a replacement DLL is looked for before it is downloaded |
| `msoa scan <app>` | Read-only report: gate, architecture, DLLs, manifest, verdict |
| `msoa inspect <app>` | Full report: PE header, imports, manifest, package identity |
| `msoa compat <app>` | The plan, item by item, and the command that does it (`--json` for scripts) |
| `msoa translate <app>` | Produce a copy Windows accepts on this PC |
| `msoa install <app>` | Translate, register the result (packages) and put a shortcut on the Desktop |
| `msoa run <app>` | Start it with the compatibility layer it expects, writing nothing |
| `msoa convert <input> -e <ext>` | Carry the bytes to another container (`zip`, `iso`, `dmg`, `exe`, `app`) on any host; patches nothing |
| `msoa optimize <path>` | Profile the payload, pick the zip plan with MSoA-0.5B, pack and verify it (`--goal size|speed|balanced`, `--dry-run`, `--pull`) |
| `msoa bench` | Score the optimiser on twelve generated payloads (`--json`, `--keep DIR`) |
| `msoa layer <app> --layer NAME` | Record a per-user layer; `--list` shows them |
| `msoa unlayer <app>` | Remove one again (`--all` clears every entry) |
| `msoa layers` | The layers Windows offers and what version each one reports |
| `msoa shim <app>` | Stand in for the DLLs this PC does not have, so the app starts (`--dry-run`, `--emit-source DIR`) |
| `msoa revert-shim <app>` | Delete the stubs and their records again |
| `msoa revert <folder>` | Undo a translation from its `.msoa-orig` backup |
| `msoa history` | Past translations, their result and what they changed |
| `msoa plugins` | The third-party steps a translation runs; `msoa plugins check` validates the file |
| `msoa online` | Check the network MSoA uses: GitHub, the build table, the mirror (`--json`, `--strict`) |
| `msoa self-update` | Install the latest GitHub release (`--dry-run` shows which) |
| `msoa sysupdate` | Refresh the Windows build table (`--dry-run`, `--source`, `--force`) |
| `msoa update <app|name>` | Translate a newer build of an app you translated: the source is `--repo`/`--url` or the one its report records (`--check`, `--asset`, `--dry-run`) |
| `msoa update-all` | The same for every app `msoa history` lists, one by one, with a summary (`--check`, `--dry-run`) |
| `msoa version`, `msoa help [command]`, `msoa uninstall [--purge]` | The usual |

Options are written `--`-style even on PowerShell, because the command names
come first and stay the same as the macOS side:
`msoa translate App.exe --target 19045 --as-invoker`.

`msoa install` leaves a `<App> (MSoA).lnk` shortcut on the Desktop that points at
the registered executable and keeps the app's own icon; `--no-desktop` skips it,
the same option name as on macOS.

A missing DLL is handled the same way it is on macOS: `translate` (and so
`install`) first looks for a copy that is already on this PC — `MSOA_LIBRARY_PATH`
and the MSoA library folder — then for an open-source build in the project's
GitHub releases, checks its architecture, and copies it next to the translated
`.exe`, where the Windows loader looks first. Nothing is installed system-wide.
When nothing can be found, the DLL is reported and the open-source projects that
build it are named, or it is called vendor-only so you know a replacement app is
the way forward. `--no-fetch` turns the lookup off. Add `--shim` and whatever is
still missing becomes a stub DLL beside the copy, so the app starts instead of
refusing to.

Short aliases exist so a habit carries over: `plan` → `compat`, `patch` →
`translate`, `net` and `status` → `online`, `hw` → `hardware`, `info` →
`version`, `selfupdate` → `self-update`, `unshim` → `revert-shim`, `--version` and
`-V` → `version`, `--help` and `-h` → `help`. A path as the first word means
`compat`: `msoa .\SomeApp.msix --json` is `msoa compat .\SomeApp.msix --json`.

### translate options

```
--target <build|version>  Gate the app at this Windows instead of this PC.
                          A build number (19045) or a full version (10.0.19045);
                          2600 (Windows XP) is the oldest MSoA names, and an
                          MSIX needs 10240 (Windows 10) or newer
-o, --output <dir>        Where to write the result
                          (default: %LOCALAPPDATA%\MSoA\apps)
--as-invoker              Lower requestedExecutionLevel to asInvoker: run as the
                          current user instead of demanding administrator (.exe)
--manifest-os <name>      Rewrite supportedOS to vista, win7, win8, win81 or
                          win10, so the app sees the older Windows it expects (.exe)
--no-pe                   Leave the PE header alone (.exe)
--layer <NAME|auto>       Record a compatibility layer for the copy and put it in
                          the .msoa.cmd launcher (.exe)
--replace                 Delete the original once the copy verifies (.exe)
-f, --force               Replace an existing output
-n, --dry-run             Analyse and report, write nothing
--strict                  Exit 1 when a check after writing does not hold
--no-fetch                Do not look for a missing DLL at all; just report it
                          (default: use a copy already on this PC, else fetch an
                          open-source build and put it next to the copy)
--repo owner/name         Record where this package came from, so a later
--url <url>               `msoa update` can find a newer one. Nothing is
                          downloaded or looked up: it is one `origin:` line in
                          the report, and `msoa history` reads that report as
                          before
--shim                    When a DLL is still missing after the lookup, write
                          a stub for it beside the copy so the app starts (.exe)
--no-pack                 MSIX: leave the unpacked folder, do not call makeappx
```

`translate` needs a real Windows host: it reads and rewrites the actual file. On
a non-Windows host `MSOA_ALLOW_UNSUPPORTED=1` lets `scan`, `compat` and `doctor`
run, which is how the test suite works on Linux, but translation is refused.

## Third-party steps (`msoa plugins`)

A plugin is a step MSoA did not write, run on the copy `translate` has just
produced. It is a line in a file, not a change to MSoA's scripts:

```text
name<TAB>stage<TAB>command
```

The file is `%APPDATA%\MSoA\plugins.tsv`; `MSOA_PLUGIN_FILE` names another one.
Blank lines and lines that start with `#` are skipped, and the three columns are
separated by real tabs:

```text
# name    stage           command
stamp     post-translate  powershell -File C:\Tools\stamp.ps1
```

One stage exists today. `post-translate` runs as soon as the translated copy has
been written and lowered — before the launcher, the `.msoa.json` record and the
registration — so a plugin can change what the copy contains and everything MSoA
writes afterwards describes what actually shipped. Plugins run in the order the
file lists them.

The command runs through `cmd.exe /c`, with the working directory set to the
parent of the translated copy and these variables in the environment:

| Variable | Value |
| --- | --- |
| `MSOA_PLUGIN_NAME` | the name from the first column |
| `MSOA_PLUGIN_STAGE` | `post-translate` |
| `MSOA_PLUGIN_APP` | the translated folder (the package folder for an MSIX) |
| `MSOA_PLUGIN_INPUT` | the input you gave `translate` |
| `MSOA_PLUGIN_ROOT` | MSoA's own directory, for a plugin that wants its data |

`MSOA_PLUGIN_TIMEOUT` is how many seconds a plugin gets — 60 by default, and a
value that is not a number also means 60. A plugin that overruns is stopped and
reported.

**A broken plugin never fails the translation.** The copy is already on disk when
the stage runs, so a step that exits non-zero or overruns is a warning that names
it and its exit code, with the last lines it printed; `msoa translate` — and so
`msoa install` — still exits 0. `--dry-run` runs no plugin at all.

```
msoa plugins          what would run, and the file it reads
msoa plugins check    every problem in the file, with its line number
```

`plugins check` exits 1 when it finds one: a line without exactly three
TAB-separated fields, an empty name, an empty command, or a stage MSoA does not
know. A file that is not there is not an error for `msoa plugins`: it says
nothing runs and where the file would have to be created.

## Carrying files to another OS (`msoa convert`)

`translate` patches an app so Windows accepts it. `convert` does the opposite:
it carries the bytes from one container to another so an artifact built on one
OS opens on the other — a `.dmg` built on Windows, an `.exe` built on a Mac —
and it never patches, lowers or signs anything.

```powershell
msoa convert MyApp.app -e dmg       # mountable on a Mac, built anywhere
msoa convert MyApp.app -e exe       # PE32 stub with the payload as a zip overlay
msoa convert setup.exe -e zip       # the payload back out
msoa convert image.iso -e app       # unwrap the bundle inside
msoa convert setup.exe -e app       # a native macOS bundle around it
```

The flag is `-e` (`--to`, `--ext` and `--format` mean the same), the target is
one of `zip`, `iso`, `dmg`, `exe` or `app`, and the payload always travels as a
zip. A `.dmg` from here is ISO9660 content with a `.dmg` extension, which is
why it mounts on a Mac; an `.exe` from a non-Windows host is a minimal valid
PE32 with the payload appended as a zip overlay, which any unzip that ignores
the prefix — or `msoa convert app.exe -e zip` — recovers. `--output DIR`
chooses where the wrapper lands, `--force` replaces an existing one and
`--dry-run` prints the plan without writing anything. Unlike `translate`,
`convert` runs on any host, including a non-Windows one.

The wrappers are made to look native on the system they land on. A payload
that already is a macOS `.app` is carried as that `.app`. Anything else, with
`-e app`, becomes a real macOS bundle on this Windows host too —
`Contents/Info.plist` with a bundle identifier and a version, `PkgInfo`, the
`.icns` icon from `data/AppIcon.icns` and `Contents/MacOS/launcher`, which
expands `Payload.zip` into `~/Library/Application Support/MSoA/Wrappers/<name>`
and opens the result with Launch Services. A payload that already is a single
Windows `.exe` is carried unchanged, so it is the real executable and runs
natively rather than sitting behind a stub. Folders built on Windows keep
their bytes but not the executable bit: on the Mac, `chmod +x
Contents/MacOS/launcher` if the copy lost it.

## Verdicts

`scan`, `compat` and `inspect` answer with one word:

| Verdict | Meaning |
| --- | --- |
| `ready` | Windows accepts it as it is. |
| `translatable` | The package asks for a newer Windows than this PC has. |
| `missing-dependencies` | A DLL the loader needs is not installed. `translate` can satisfy it: a build already on this PC, or an open-source release, is copied next to the copy. |
| `blocked` | No code for this CPU (an arm64 binary on x64, say). Nothing can fix that. |
| `no-declared-gate` | An unpackaged `.exe`: it decides at runtime, so the layer is the answer. |
| `unreadable` | Not a Windows executable or package MSoA can read. |

## What `translate` writes

An `.exe`:

```
%LOCALAPPDATA%\MSoA\apps\<name>\
  <name>.exe          the patched copy
  <name>.msoa.cmd     a launcher that sets __COMPAT_LAYER and starts the copy
  <name>.msoa-orig    the original bytes, so msoa revert can undo everything
  <name>.msoa.json    what changed, with the values before and after
```

An `.msix` / `.appx`:

```
%LOCALAPPDATA%\MSoA\apps\<name>_<version>_msoa\
  AppxManifest.xml    with MinVersion lowered
  ...                 the rest of the package
```

The stale `AppxBlockMap.xml` and the now-invalid `AppxSignature.p7x` are dropped,
because a signature cannot survive an edit. Install the result with

```powershell
Add-AppxPackage -Register .\AppxManifest.xml     # developer mode, unsigned
```

or repack and sign it with `makeappx`/`signtool` and a certificate you own
(`translate` calls `makeappx` automatically when it is installed, unless
`--no-pack` says not to).

## The manifest of an .exe

`translate` rewrites the manifest in place, and only when the new XML fits the
resource the file already reserves. All three edits it makes are shorter than
what they replace or exactly as long, so they always fit; a manifest that would
*grow* is refused with a message instead of a broken executable:

```
[!] manifest not rewritten: the new manifest needs 1204 bytes, the file reserves 1023
```

## `msoa run`

```powershell
msoa run "C:\Apps\Old\setup.exe"                  # the layer the binary expects
msoa run "C:\Apps\Old\setup.exe" --layer WIN8RTM
msoa run app.exe --no-layer                       # exactly what Windows would do
msoa run tool.exe --wait -- /silent               # wait and return its exit code
```

Without `--layer`, `msoa run` reads the PE header and picks the layer a binary of
that vintage usually wants: a Windows 7 binary gets `WIN7RTM`, a Vista one
`WINVISTARTM`, and so on. It sets `__COMPAT_LAYER` for that one process and
restores the environment afterwards, so nothing is left behind.

## Compatibility layers

`msoa layers` prints the table below; `msoa layer` records one for every launch,
`msoa unlayer` removes it.

| Layer | The app sees | Use it for |
| --- | --- | --- |
| `WINXPSP3` | 5.1.2600 (Windows XP SP3) | very old installers |
| `WINVISTARTM` | 6.0.6000 (Windows Vista) | 2007-era applications |
| `WIN7RTM` | 6.1.7600 (Windows 7) | the usual answer for "requires Windows 7" |
| `WIN8RTM` | 6.2.9200 (Windows 8) | 2012-era applications |
| `WIN81RTM` | 6.3.9600 (Windows 8.1) | 2013-era applications |
| `WIN10RTM` | 10.0.10240 (Windows 10, first release) | apps that distrust a new build |
| `RUNASINVOKER` | nothing — it ignores a requested elevation | an app that demands administrator |
| `HIGHDPIAWARE` | nothing — Windows scales the window | a blurry window on a high-DPI screen |
| `DISABLEDXMAXIMIZEDWINDOWEDMODE` | nothing — the window manager changes | a game stuck in borderless full screen |

More than one layer is allowed and they are stored in one value:
`msoa layer app.exe --layer WIN7RTM,HIGHDPIAWARE` writes `~ WIN7RTM HIGHDPIAWARE`.
`msoa layer app.exe --layers "WIN7RTM HIGHDPIAWARE"` is the same thing, and
`msoa layer app.exe --remove` deletes the entry.

```powershell
msoa layer "C:\Apps\Old\setup.exe" --layer WIN7RTM
msoa layer --list                     # every entry this user has
msoa unlayer "C:\Apps\Old\setup.exe"
msoa unlayer --all
```

Nothing else is touched: the value is the app's full path and the data is the
layer string, so deleting the value in `regedit` undoes it just as completely.
No administrator and no system setting is involved, and the result is visible
under the app's Properties → Compatibility tab.

## Where a replacement DLL comes from (`msoa libraries`)

When an import is missing, `translate` looks for a copy that is already on this
machine before it downloads anything. `msoa libraries` prints that order, with
what each folder actually holds:

```
MSoA libraries
  MSOA_LIBRARY_PATH  C:\Tools\dlls;D:\packs

  looked in, in this order, before anything is downloaded:
  [ok] C:\Tools\dlls  (4 .dll)
  [ ]  D:\packs  (missing)
  create it with: mkdir "D:\packs"
```

The order is every folder in `MSOA_LIBRARY_PATH` (`;` between them, in the order
written) and then the pack folder, `MSOA_LIBRARY_PACK` (default
`<state>\frameworks`), where a fetched build is kept. The count is recursive but
stops two folder levels down, so pointing it at a huge tree costs nothing.

A copy found in one of them wins over a download: it is copied next to the
translated `.exe`, where the loader looks first, and no request is made at all.
`--no-fetch` turns the download off entirely. The command exits 0 even when
every folder is missing, and it runs on a host that is not Windows, reading the
same variables.

```powershell
set MSOA_LIBRARY_PATH=C:\Tools\dlls
set MSOA_LIBRARY_PATH=C:\one;D:\two
msoa translate .\SomeApp.exe --no-fetch
```

## Standing in for a DLL this PC does not have (`msoa shim`)

Windows stops an app before `main()` when a DLL in its import table is not on the
PC — *"The code execution cannot proceed because D3DCOMPILER_47.dll was not
found"* — and no compatibility layer changes that, because the file really is
not there.

`msoa shim` writes a stand-in DLL beside the executable. It exports every
function the app imports from the missing DLL, each one returning zero, and
because the Windows loader searches the app's own folder before `System32` the
stub is found and the app starts. Nothing is installed system-wide and no byte of
the app changes, so undoing it is a file delete.

```powershell
msoa shim .\SomeApp.exe --dry-run      # what would be stubbed
msoa shim .\SomeApp.exe                # write the stubs, verify them
msoa shim .\SomeApp.exe --emit-source .\stubs   # plus .def files for a toolchain
msoa revert-shim .\SomeApp.exe         # delete them again
msoa translate .\SomeApp.exe --shim    # the same step inside a translation
```

`msoa scan`, `msoa compat` and `msoa inspect` name the gap the same way the macOS
port does, so the two verdicts read alike:

```
Gate open, API absent: MSOA_MISSING_47.dll — no implementation, every import returns zero.
```

That is the whole of what a stub can promise on Windows: fixed constants and
data do not exist here, so there is no rebuilt half — only the missing one.

No compiler is involved: `win/lib/55-shim.ps1` writes the PE file byte by byte —
DOS and PE headers, one `.text` section holding the export directory and the stub
body, a `.reloc` page, a recomputed checksum — so this works on Windows XP SP3
and a stock Windows 7 as well. After writing, shim reads every stub back, checks
that the export table answers each imported name and each imported ordinal, and
prints `verified` only when it does.

`--emit-source DIR` is for a toolchain that wants to build the DLL for real. For
every stub it also writes a `<library>.def` module definition file (`LIBRARY`,
then an `EXPORTS` section with one `name @ordinal` line per export, numbered the
way the stub answers), an `index.tsv` whose three TAB-separated columns are
library, definition file and symbol count, and a short `README.txt` saying what
the folder is. MSoA needs none of it — it writes the stub PE itself and uses no
compiler — the stubs and the record are unchanged, and `revert-shim` removes the
stubs while leaving that folder alone. With `--dry-run` the folder is not even
created: the run says what it would write and stops there.

Every stubbed DLL and function is printed and recorded in `<app>.msoa-shim` and
`<app>.msoa-shim.json`; the shape of the JSON is published in
`data/schemas/msoa-shim-windows.schema.json`. `revert-shim` removes only the
files that record names, so a real DLL someone put in the folder is left alone,
and `msoa revert` removes the stubs along with the rest of a translation.

Three limits, stated rather than hidden:

* a stub answers zero, not an implementation: the feature that needs the DLL
  stays broken, usually as an empty window or a null result
* on 32-bit x86 a `stdcall` import also expects the callee to pop its arguments,
  and a stub cannot know how many there are. 64-bit code passes them in
  registers, so the x64 and arm64 stubs are the ones to rely on
* the stub wins over `System32` while it sits next to the `.exe`. If the real
  runtime is installed later, run `msoa revert-shim` first

## `msoa compat --json`

`--json` prints schema 1 and nothing else, so a wrapper or a support script does
not have to parse prose. It follows the macOS plan, with the fields Windows can
fill in:

```json
{ "schema": 1, "generator": "msoa 1.0.0", "kind": "msix",
  "name": "SomeApp", "version": "1.2.3.0",
  "host": { "os": "Microsoft Windows 11 Pro", "version": "10.0.22631", "build": 22631, "arch": "x64" },
  "requires": { "build": 26100, "version": "10.0.26100.0", "source": "msix", "label": "24H2" },
  "architectures": "x64", "architecture": { "ok": true, "emulated": false, "reason": "" },
  "gate": { "needsPatch": true, "requiredBuild": 26100, "hostBuild": 22631 },
  "manifest": { "source": "package", "executionLevel": "asInvoker",
                "maxVersionTested": "10.0.26100.0", "supportedOs": [] },
  "pe": { "machine": "x64", "subsystem": "windows", "osVersion": "10.0",
          "subsystemVersion": "10.0", "dotnet": false, "signed": true },
  "frameworks": [ { "name": "VCLibs", "minimum": "14.0", "present": true } ],
  "libraries": [ { "name": "KERNEL32.dll", "state": "present", "functions": 3, "shim": false } ],
  "compatibility": { "layers": [] },
  "advisory": [],
  "verdict": "translatable",
  "plan": ["translate"],
  "command": "msoa translate 'SomeApp.msix'" }
```

The fields are the ones the analysis actually produces; `kind` is `exe` or
`msix`, `libraries[].state` is `present`, `api-set` or `missing`, and
`compatibility.layers` is filled for an `.exe` with the layer table, the version
each one reports and which one MSoA would suggest.

The shape is written down in `data/schemas/msoa-compat-windows.schema.json`
(Draft 2020-12), and the test suite validates the document the command prints
against it — a field that changes shape fails a test instead of a script
somewhere down the line.

## The network

Every request MSoA makes goes through one layer (`win/lib/70-net.ps1`): retries
with a connect and total timeout, a real `User-Agent` (`msoa/<version>`), an
optional GitHub token, the jsDelivr mirror, a conditional cache and an offline
switch. `msoa online` shows what it sees:

```powershell
msoa online               # every endpoint, its status and how long it took
msoa online --strict      # exit 1 if one of them failed (good in a script)
msoa online --json        # schema 1, for a wrapper or a bug report
msoa online --timeout 10  # per-request timeout for this run
```

Three endpoints are probed, and nothing is downloaded, installed or changed:
GitHub's repository API (what `self-update` talks to), the build table from
`raw.githubusercontent.com`, and its `cdn.jsdelivr.net` mirror.

## The build table

`data/win-builds.tsv` maps a build number to the release name Windows marketing
uses, and to the family that decides whether a build is reported as Windows 10 or
Windows 11:

```
10240   1507    10
19045   22H2    10
22000   21H2    11
22631   23H2    11
26100   24H2    11
26200   25H2    11
```

That family column is not decoration: `ProductName` in the registry still says
"Windows 10" on Windows 11, so the build number is the only honest source. The
table covers 10240 (Windows 10 1507) through 26200 (Windows 11 25H2), nineteen
builds; an unknown build is reported by number, not guessed at.

Builds older than 10240 are not in the table on purpose: they are named by the
version a layer reports, `Windows XP (5.1.2600)` through
`Windows 8.1 (6.3.9600)`, and anything in between is reported as
`Windows build <n>` rather than given a family it does not have.
`--target 7600` is therefore a real request: it lowers the PE header of an
`.exe` to 6.1, which is what an app from the Windows 7 era expects to see.

### Keeping it current (`msoa sysupdate`)

The table ships with the install, and `msoa sysupdate` refreshes it from the
repository, saying exactly what changed:

```
msoa sysupdate                       # refresh from main
msoa sysupdate --dry-run             # what would change, write nothing
msoa sysupdate --source <url|file>   # a mirror, or a copy on disk
msoa sysupdate --force               # accept a table shorter than this one
```

Every line of the new table is validated before anything is written: three
TAB-separated columns, a positive build number, and a family of `10` or `11`. A
table that does not parse, an empty one, a failed download, and one with fewer
rows than the local table are all errors — in each case the file on disk is left
alone (the last one only needs `--force`). The rows are compared with the local
table and printed as `+ build release family`, `- …` or `~ build: old -> new`.

The old file is kept as `win-builds.tsv.msoa-orig` beside the table, and written
once: a later run does not overwrite the backup with an already updated table.
`--dry-run` downloads, validates and prints, and writes nothing at all.
`MSOA_OFFLINE=1` says it cannot download and exits 1, with the table untouched.

This is not the macOS command. There, `msoa sysupdate` also adapts framework
packs; Windows has no pack to adapt, because the DLLs MSoA replaces are copied
next to the app that imports them. So this refreshes the build table only, and
nothing else on the PC changes: no registry, no installed app, no DLL.

### Updating an app (`msoa update`)

On macOS `msoa update` reads the app's own Sparkle feed. Windows apps do not
publish one, and MSoA does not guess where a download lives: the source is
either given to the command or recorded when the package was translated.

```
msoa update MyApp                                   # the source its report names
msoa update MyApp --check                            # compare, download nothing
msoa update MyApp --repo Ciao22/MyApp --asset x64    # the newest GitHub release
msoa update MyApp --url https://example.com/MyApp-2.0.exe
msoa update C:\Apps\MyApp\MyApp.exe --repo Ciao22/MyApp --dry-run
```

The app is a path (`.exe`, `.msix`, `.appx`, or a folder holding one) or the name
of an app `msoa history` already lists. A name is matched against the `input`
line of the reports; when two translations share it, the candidates are listed
and nothing is touched.

**Where the new package comes from**, in this order:

1. `--repo owner/name` — `releases/latest` of that repository, through the same
   network layer as everything else (`MSOA_OFFLINE`, the mirror, retries,
   `MSOA_GITHUB_TOKEN`).
2. The origin the translation recorded: `msoa translate App.exe --repo
   owner/name` (or `--url <url>`) writes one `origin: repo owner/name` or
   `origin: url <url>` line into the report `msoa history` reads. It downloads
   nothing — it is a note, and history reads that report as it always did.
3. `--url <url>` — one file you point at.

With none of the three the command says so and exits 1: download the new build
yourself and run `msoa install <file>`.

**What it compares.** `FileVersion` (or `ProductVersion`) from the version
resource of an `.exe`, `Identity Version` from an MSIX. If the version cannot be
read, the command says so and stops rather than guessing. Equal or older says
`up to date: <version>` and exits 0. `--check` prints the copy in place, the
release, the asset URL, and downloads nothing.

**Choosing the asset.** Only names ending in `.exe`, `.msix`, `.msixbundle`,
`.appx` or `.zip`; a `.pdb` never counts; `--asset <text>` keeps only the names
containing that text. Preference: the kind of package the app itself is, this
machine's architecture when a name says one, then an `.msix`/`.appx` over a
`.zip`, then the first. A `.zip` is unpacked and the package inside it is used.
When nothing fits, the assets are listed and the command exits 1.

**When there is a newer one:**

- `.exe` — downloaded, checked against the size the release publishes, translated
  into a scratch folder, and only then put in place of the old copy. A release
  usually names its file `MyApp-2.0.0.exe` while the copy in use is `MyApp.exe`,
  so the new one goes in under the name already there. The old file stays beside
  it as `<name>.msoa-old`. If the translation fails, the old copy is untouched
  and the command exits 1.
- `.msix` / `.appx` — translated into a folder and handed back. Nothing is
  registered: a modified package has to be signed again or installed in
  developer mode, which is a decision the user makes, not a side effect. The
  command prints the path and the exact `msoa install "<path>" --force` to run.

The destination is the folder of the previous translation when its report says
so, otherwise translate's default output. `--dry-run` prints the asset, the
destination and the commands it would run, and writes nothing.

What it does not do: there is no feed to poll, so nothing checks for updates on
its own, and nothing runs on a schedule. A release that publishes no asset MSoA
can translate is reported, not guessed around.

#### All of them at once (`msoa update-all`)

On macOS the registry of translated apps is a file. Here it is the report folder
`msoa history` reads, and `msoa update-all` walks exactly that:

```
msoa update-all --check     # compare every app, write nothing, print a table
msoa update-all --dry-run   # the same table plus where each one would go
msoa update-all             # update what can be updated
```

- one entry per app: the same translation in several reports counts once, and
  the newest report for it wins, including the origin it recorded;
- a report whose copy is gone is `skipped` (`copy is gone`), not an error;
- an app whose translation recorded no origin is listed as `no origin` and left
  alone — the command does not guess where a package lives — and the summary
  says how to give it one: `msoa translate <file> --repo owner/name`;
- every app with an origin goes through exactly the steps above: the same
  release, the same version comparison, the same asset choice, the same
  `.msoa-old` swap or handed-back package;
- a failure is recorded with its reason and the walk carries on to the next app:
  nothing stops halfway, and nothing is registered silently.

The summary always closes the run, `updated 1, up-to-date 2, failed 0, skipped 1,
no origin 1`, and the exit code is 1 when an app failed and 0 otherwise — a
skipped app and one without an origin are reported, not failed. `--check`
downloads no package and writes nothing; it prints the table as `app  now ->
remote  (what it came to)`, and `--dry-run` adds the destination folder and the
command it would run.

## Environment

The names match the macOS side, so a script can drive both:

| Variable | Meaning |
| --- | --- |
| `MSOA_OFFLINE=1` | make no network request at all |
| `MSOA_NET_TIMEOUT` | per-request timeout in seconds (default 30) |
| `MSOA_NET_RETRIES` | retries after a transient failure (default 2) |
| `MSOA_GITHUB_TOKEN` | authenticate `api.github.com` (`GITHUB_TOKEN`, `GH_TOKEN` are read too) |
| `MSOA_MIRROR=off` | never fall back to `cdn.jsdelivr.net` |
| `MSOA_CACHE_TTL` | how long a cached answer stays fresh (default 300) |
| `MSOA_STATE_DIR` | where reports and the cache live (default `%LOCALAPPDATA%\MSoA`) |
| `MSOA_DEFAULT_OUTPUT` | where translated copies go (default `%LOCALAPPDATA%\MSoA\apps`) |
| `MSOA_REPO`, `MSOA_REF` | the repository and ref `self-update`, `online` and the installer use |
| `MSOA_PREFIX` | where `install.ps1` installs, when it cannot be told with `-Prefix` |
| `MSOA_PLUGIN_FILE` | the plugin file, instead of `%APPDATA%\MSoA\plugins.tsv` |
| `MSOA_PLUGIN_TIMEOUT` | seconds a plugin gets before it is stopped (default: 60) |
| `MSOA_LANG` | the language of the messages — see *Localization* below |

Third-party steps exist — `msoa plugins` reads
`%APPDATA%\MSoA\plugins.tsv` the way the macOS side reads `~/.msoa/plugins.tsv`,
with the same `post-translate` stage and the same `MSOA_PLUGIN_*` variables, and
the runner is `win/lib/88-plugins.ps1`.

Overrides that exist so the suite can run away from Windows, and for
development:

| Variable | Meaning |
| --- | --- |
| `MSOA_LAYER_STORE` | use a JSON file instead of `HKCU` for layers |
| `MSOA_SYSTEM32` | the directory the DLL check searches |
| `MSOA_LIBRARY_PATH` | `;`-separated folders searched for a missing DLL before anything is downloaded |
| `MSOA_LIBRARY_PACK` | where a found or fetched DLL is kept (default: `<state>\frameworks`) |
| `MSOA_DATA` | the directory the build table is read from |
| `MSOA_OS_VERSION`, `MSOA_OS_BUILD`, `MSOA_OS_PRODUCT`, `MSOA_OS_RELEASE` | pretend to be another Windows build |
| `MSOA_ARCH` | pretend to be another CPU architecture |
| `MSOA_ALLOW_UNSUPPORTED=1` | run on a host that is not Windows (development only) |

## Localization

The catalogues are the macOS ones — `data/i18n/it.tsv` and `data/i18n/ja.tsv`,
two columns, the English line and its translation, regenerated with
`tools/i18n-build.sh`. Nothing is copied into `win/`, so the two ports cannot
drift apart.

The language comes from `MSOA_LANG` first, then from the locale the shell
exports (`LC_ALL`, `LC_MESSAGES`, `LANG`), and on Windows, when none of them is
set, from the language Windows itself is in. `it`, `it_IT`, `it-IT` — in any
case — pick Italian, `ja` and its territories pick Japanese, and anything else,
`en` included, prints the messages as they are written in the code.

The key is the whole English line, spaces and all: `  Nothing to do: the app can
open as it is.` is a key of its own, and the same sentence without the leading
spaces is not. A line the catalogue does not hold stays English — that is the
contract, not a gap: the rows are the messages the two ports share, and the
ones that exist only on Windows have no translation to show.

With a language other than English the console is switched to UTF-8 when MSoA
starts, because a Windows PowerShell 2.0 console is not, and the Japanese would
arrive as `?`.

## Tests

```powershell
pwsh -NoProfile -File win\tests\smoke.ps1
```

600 checks, and they run on Windows, Linux and macOS. The suite builds its own
PE and MSIX fixtures (`win/tests/fixtures.ps1`), so it needs no sample app:
everything that would need a real Windows machine goes through the overrides
above. It covers the PE reader, the manifest rewriter, the package gate, the
layer store, the network layer, the JSON shapes, the installer and every command
through the installed shim. The update path is checked against the same fake
HTTP queue the network layer uses, with one more stand-in: the version resource
of an `.exe` is read through .NET, which only Windows does, so the suite supplies
that one value and tests the honest "cannot read it" answer with a file the
stand-in does not cover. `update-all` gets reports written by hand in a state
folder of its own and a fake release per URL, so one app can fail while the
others are updated, skipped or found up to date in the same run. The optimiser is checked against the macOS numbers
on a known profile, from a sentence, on incompressible bytes, through a `--pull`
that is served from a folder so the test needs no network, and on the archive
layout — the same entry names `tests/ai.sh` pins on the macOS side, for a tree
with a nested and an empty folder and for a single file.

One section exists for the PowerShell 2.0 floor: it scans every shipped script
for the constructs 2.0 lacks — `[ordered]`, `[pscustomobject]`, the JSON
cmdlets, `Invoke-WebRequest`, `Get-CimInstance`, `Expand-Archive`,
`Get-Content -Raw`, `$PSScriptRoot`, `-File` on `Get-ChildItem`, `-in` — and it
runs the fallbacks themselves: the built-in JSON reader and writer through
`compat --json`, and Explorer's zip support through `MSOA_LEGACY_ARCHIVE=1`,
which only a Windows runner can do. No CI image ships the PowerShell 2.0 engine,
so the floor rests on that scan, on the 5.1 job and on the limits below — a
claim about XP that no runner has executed is written down as a limit, not as a
pass.

What the overrides cannot prove is left to `.github/workflows/e2e-windows.yml`,
which runs on every push to `main`:

- the suite on `ubuntu-latest` with PowerShell 7 (fast feedback on the logic);
- the suite on `windows-2022` and `windows-latest`, with PowerShell 7 **and**
  Windows PowerShell 5.1 — including Explorer's zip path, which only a Windows
  runner can exercise;
- the PowerShell 2.0 clients against the real network
  (`MSOA_LEGACY_HTTP=1`, `MSOA_LEGACY_COMPAT=1`), so the WebRequest client and
  the built-in JSON are not only tested through the suite's own fake;
- `detect`, `hardware` and `doctor` on a real PC;
- `inspect` and `compat --json` on a real `powershell.exe`;
- `translate` of a real binary, a re-read showing the lowered PE version, and
  `revert` restoring the original SHA256;
- `layer` writing the real `HKCU\...\AppCompatFlags\Layers` value and `unlayer`
  removing it;
- `run cmd.exe --layer WIN7RTM --wait` returning the child's exit code 3;
- an MSIX that asks for build 99999 lowered to this PC's build, with the stale
  signature and block map gone;
- `online` against the real network, offline mode, `self-update --dry-run`, and
  `help` for every command.

## Files

```
install.ps1              the installer
win/bin/msoa.ps1         entry point
win/bin/msoa.cmd         the shim Windows users type
win/lib/00-common.ps1    output, versions, paths, JSON, text files
win/lib/05-compat.ps1    the PowerShell 2.0 backends: JSON, HTTP, zip, WMI
win/lib/10-host.ps1      the host: version, build, release name, architecture, layers
win/lib/20-pe.ps1        PE reader/writer: header, imports, resource manifest, checksum
win/lib/30-manifest.ps1  the .exe manifest and the MSIX package
win/lib/40-analyze.ps1   analysis, verdicts, scan, inspect, compat (schema 1 JSON)
win/lib/50-translate.ps1 translate, install, run, revert, history, reports
win/lib/65-convert.ps1  transport wrappers between containers (convert)
win/lib/60-layer.ps1     the per-user compatibility layer store
win/lib/70-net.ps1       the one network layer, online, self-update
win/lib/71-update.ps1    newer builds: the origin, the version, the swap (update)
win/lib/85-ai.ps1        MSoA-0.5B: profile, score, pack, verify, --pull
win/lib/86-bench.ps1     MSoA-bench: the twelve payloads, measured
win/lib/76-libraries.ps1 where a replacement DLL is looked for (libraries)
win/lib/79-sysupdate.ps1 refresh the Windows build table (sysupdate)
win/lib/88-plugins.ps1   third-party steps: the file, the stage, the runner
win/lib/90-cli.ps1       help, detect, hardware, doctor, layers, uninstall, dispatch
win/tests/smoke.ps1      the test suite
win/tests/fixtures.ps1   PE and MSIX fixtures the tests build
win/tests/schema-validator.ps1   the JSON Schema keywords the suite checks with
data/win-builds.tsv      build number -> release name
data/schemas/msoa-compat-windows.schema.json   the shape of `compat --json`
data/i18n/it.tsv, ja.tsv the message catalogues, the same files macOS reads
```

## Limits

- **On Windows XP the network is out of reach.** GitHub and jsDelivr only speak
  TLS 1.2, and the newest .NET XP can carry is 4.0, which does not. `msoa
  online`, `self-update` and the download half of `install.ps1` therefore fail
  there at the handshake and say so. Everything local works — `scan`, `compat`,
  `translate`, `run`, `layer`, `layers`, `revert`, `history` — and so does the
  installer from a checkout (`powershell -File .\install.ps1`), because it
  copies files instead of downloading them. `MSOA_OFFLINE=1` states that
  explicitly instead of waiting for a timeout.
- **A newer Windows cannot be simulated.** Layers lie downwards. Installing a
  Windows 11 feature that Windows 10 does not have is not something any tool can
  do, and `msoa compat` says so.
- **An arm64 binary still needs an arm64 PC.** An x64 or x86 binary runs on
  arm64 under the emulator, and on x64 x86 runs under WOW64; the other directions
  do not exist.
- **MSIX binaries are archives, not programs.** A package's files are checked
  against hashes and a signature; lowering the gate lets it install, but a
  package whose code calls a missing API still fails at run time, exactly like a
  translated `.app` after a shim.
- **A signed `.exe` stops being signed.** Patching a byte invalidates
  Authenticode. Windows still starts the copy; SmartScreen may complain.
- **Registering an edited MSIX needs developer mode** (or a certificate you
  own), because the signature cannot survive the edit.

## MSoA-0.5B — the optimiser on Windows

The optimiser runs here too, with the same model and the same five plans as the
macOS build:

```powershell
msoa optimize C:\Build\dist
msoa optimize "Downloads" --goal speed
msoa "compress this folder" C:\Build\dist
msoa ai --pull                       # download the weights from Hugging Face
```

The scorer is a PowerShell port of the same 30-feature network — a stock Windows
has no `awk`, so `win/lib/85-ai.ps1` reads `data/ai/student.tsv` and runs the
tanh layers itself. The numbers agree with the macOS runtime to four decimals,
and the suite checks one known profile against it, so the two builds cannot
drift apart silently. The model and the profile line are read with the invariant
culture, so an Italian Windows loads the same weights and `msoa ai` prints the
same numbers — and the same valid JSON — as an English one.

What the host can execute is measured, not assumed. On Windows 10 1803 and newer
`tar.exe` is bsdtar, and it writes a zip at a chosen deflate level and with
bzip2, so all five plans are real. Where only .NET zip is available (XP, or a
system without `tar.exe`) there is no level knob and no bzip2, so the model
chooses between `store` and the default deflate and the command says so.

The archive has the same layout on both builds, and both suites pin it: a
directory becomes its contents at the root with no `./` prefix and one entry per
folder (empty ones included), and a single file is stored under its own name.
That is `zip -r out.zip .` on macOS and bsdtar with the top-level names on
Windows; passing `.` to bsdtar would write `./name` and `./` and produce a
different archive for the same tree.

One feature cannot be identical: the model learned `gzip_ratio` from `gzip -9`
samples, and `GZipStream` offers `Fastest`/`Optimal` only. On the 54 training
payloads, measured with the same 64 KiB sample, the default level sits 0.0031
above level 9 on average (worst case 0.0139, a 16 KiB source tree), and feeding
the network either number changes **no plan choice in all 162 payload/objective
decisions** — so there is nothing to calibrate and the port measures at the
default. `tools/gzip-ratio-check.py` reproduces that comparison; the sample
size, which did matter, was the thing aligned to 64 KiB.

`msoa ai --pull` downloads the trained weights from
[Hugging Face](https://huggingface.co/Ciao22/MSoA-0.5B) and validates them before
swapping them in; a failed download leaves the bundled model untouched. Training
is not available on this port — it needs `python3` and the measurement tree,
which only the unix tree ships — so here the model is downloaded, never fitted.

The port is tested twice: a 308-check suite that runs on Windows, Linux and
macOS, and an end-to-end job on `windows-2022` and `windows-latest` with both
PowerShell 7 and Windows PowerShell 5.1, which inspects a real binary, patches
and reverts it byte-for-byte, writes and removes a real registry layer, runs
`cmd.exe` under a layer and lowers the gate of a real `.msix` package.

## `msoa bench`

The same benchmark as the macOS build, on the same twelve payloads. The bytes
are generated from the shape and the size alone, so the two builds can compare
digests instead of trusting each other; the plans are measured with the zip
writer available here, so the sizes are this machine's, not a table.

```powershell
msoa bench                 # table: chosen plan, best measured, regret
msoa bench --json          # the record, one row per case and objective
```

```
  case         objective chosen     best              bytes   regret
  text-file    size       9 bzip2    9 bzip2             449   0.0000
  source-file  speed      0 store    1 deflate         63325   0.4532
  ...
  size      exact 8/12   mean regret 0.0002   mean size +0.0%   worst +0.0%
  speed     exact 5/12   mean regret 0.1539   mean size +143.5%   worst +728.2%
```

Without a bsdtar the port measures fewer plans (no `9 bzip2`, one deflate level)
and says so in the `plans` line: the benchmark measures what this Windows can
actually write, which is the point. Results for both builds are published at
[`Ciao22/MSoA-bench`](https://huggingface.co/datasets/Ciao22/MSoA-bench).

- **The optimiser packs, it does not retrain here.** `msoa optimize` runs the
  same trained model as the macOS build and can download it (`msoa ai --pull`),
  but fitting it needs `python3` and the measurement tree, which only the unix
  tree ships. On a host without `tar.exe` the zip writer has no level knob and
  no bzip2, so the model picks between `store` and the default deflate and says
  so on the same line.
- **Nothing here is a licence check bypass.** MSoA does not remove activation,
  Store DRM, or a publisher's own version check.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `msoa` is not recognised, right after installing | Open a new terminal: the `PATH` change is for new sessions. `-NoPath` installs are run by full path. |
| `running scripts is disabled on this system` | Use the installed `msoa.cmd` (it passes `-ExecutionPolicy Bypass`) or `powershell -ExecutionPolicy Bypass -File .\install.ps1` |
| `msoa` says PowerShell 2.0 is required | XP has no PowerShell until the Windows Management Framework is installed. Install it, then run `powershell -File .\install.ps1` from a checkout: on XP the download half of the one-line installer cannot reach GitHub. |
| `doctor` reports `archives: none` | The host has neither .NET 4.5 nor Explorer's zip support (a non-Windows development host, typically). Packages cannot be read there; `.exe` commands still work. |
| `translate` says the manifest does not fit | The resource is too small; MSoA will not produce a broken executable. Repack the binary with its original tool, then translate that. |
| `Add-AppxPackage failed` | Developer mode is required for an unsigned package: Settings → For developers, or sign the result yourself with `signtool`. |
| The app still says it needs a newer Windows | It checks at run time. `msoa run <app> --layer WIN7RTM` (an older Windows is all a layer can report). |
| The window is blurry on a high-DPI screen | `msoa layer <app> --layer HIGHDPIAWARE` |
| `online` reports a failure | Read its table: it names the endpoint, the status and whether the mirror answered. Behind a proxy or a shared IP, set `MSOA_GITHUB_TOKEN` to lift the anonymous 60 requests/hour limit. |
| A layer does not seem to apply | Check `msoa layer --list`: the value's name must be the executable's full path, and an app started through its own launcher may start a different file. |
| `doctor` reports a missing system directory | It runs where `%SystemRoot%\System32` cannot be read (a locked-down policy). The DLL check cannot tell present from missing there; use `MSOA_SYSTEM32`. |

## Uninstall

```powershell
msoa uninstall          # keeps your reports
msoa uninstall --purge  # removes reports too
```

It removes the installed scripts and the `msoa.cmd` shim, and refuses to run in
a source checkout. Compatibility layers are not touched: `msoa unlayer --all`
removes those, which is deliberate, because they belong to the apps you keep.
