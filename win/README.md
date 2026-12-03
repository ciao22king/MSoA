# MSoA for Windows

The Windows side of MSoA, for **Windows 10 and Windows 11**. It is a PowerShell
port of the same idea the macOS tool is built on: change the app, never the
operating system, and say honestly what cannot be fixed.

```
msoa detect
msoa compat  ~\Downloads\SomeApp.msix
msoa install ~\Downloads\SomeApp.msix
```

No administrator, no system files, no VM.

## Install

From a checkout:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

or without a checkout:

```powershell
irm https://raw.githubusercontent.com/ciao22king/MSoA/main/install.ps1 | iex
```

It installs into `%LOCALAPPDATA%\MSoA` by default (`-Prefix` changes that),
writes `%LOCALAPPDATA%\MSoA\bin\msoa.cmd` and adds that folder to the *user*
`PATH`. `-NoPath` skips the `PATH` change, `-DryRun` prints what would happen,
`-Ref <tag>` installs a release instead of `main` (that tag becomes the version
`msoa version` reports).

The port needs nothing that Windows does not ship: Windows PowerShell 5.1 is
enough, and PowerShell 7 is used when it is installed.

## What a "gate" is on Windows

This is where the Windows story differs from macOS, and where MSoA refuses to
pretend.

| Gate | Real? | What MSoA does |
| --- | --- | --- |
| `AppxManifest.xml` → `TargetDeviceFamily MinVersion` | **Yes.** Windows refuses to install the package below it: "this app requires Windows 11". | `translate` lowers it, and unpacks the package so it can be registered or signed again. |
| `requestedExecutionLevel` in the .exe manifest | **Yes.** `requireAdministrator` means the app will not start without elevation. | `--as-invoker` lowers it to `asInvoker`, so it runs as the current user. |
| `maxversiontested` in the .exe manifest | Weak: informational, and `VerifyVersionInfo` reads it. | `translate` lowers it to the target build. |
| The PE header's OS and subsystem versions | Weak: read by installers, ignored by the loader. | `translate` lowers them to the target Windows. |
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

| Command | What it does |
| --- | --- |
| `msoa detect` | This PC's Windows version, build, release name, architecture, elevation |
| `msoa hardware` | CPU, memory, and how translation is tuned for this PC |
| `msoa doctor` | Check everything MSoA needs, including the layer store and the network |
| `msoa scan <app>` | Read-only report: gate, architecture, DLLs, manifest, verdict |
| `msoa compat <app>` | The plan, item by item, and the command that does it (`--json` for scripts) |
| `msoa inspect <app>` | Full report: PE header, imports, manifest, package identity |
| `msoa translate <app>` | Produce a copy Windows accepts on this PC |
| `msoa install <app>` | Translate, then register the result (packages) |
| `msoa run <app>` | Start it with the compatibility layer it expects, writing nothing |
| `msoa layer <app> --layer NAME` | Record a per-user layer (`unlayer` removes it, `--all` clears them) |
| `msoa layers` | The layers Windows offers and what version each one reports |
| `msoa revert <folder>` | Undo a translation from its `.msoa-orig` backup |
| `msoa history` | Past translations, their result and what they changed |
| `msoa online` | Check the network MSoA uses: GitHub, the build table, the mirror |
| `msoa self-update` | Install the latest GitHub release |
| `msoa version`, `msoa help [command]`, `msoa uninstall [--purge]` | The usual |

Every command takes `-?`-less, `--`-style options, because they are command
names first: `msoa translate App.exe --target 19045 --as-invoker`.

## Verdicts

`scan` and `compat` answer with one word:

| Verdict | Meaning |
| --- | --- |
| `ready` | Windows accepts it as it is. |
| `translatable` | The package asks for a newer Windows than this PC has. |
| `missing-dependencies` | A DLL the loader needs is not installed; no gate can fix that. |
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
(`translate` calls `makeappx` automatically when it is installed).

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
| `MSOA_REPO`, `MSOA_REF` | the repository and ref `self-update` and `online` talk to |
| `MSOA_LAYER_STORE` | use a JSON file instead of `HKCU` for layers (used by the tests) |
| `MSOA_SYSTEM32` | the directory the DLL check searches (used by the tests) |
| `MSOA_ALLOW_UNSUPPORTED=1` | run on a host that is not Windows (development only) |

## Tests

```powershell
pwsh -NoProfile -File win\tests\smoke.ps1
```

206 checks, and they run on Windows, Linux and macOS. Everything that needs a
real Windows machine is either covered through the overrides above
(`MSOA_LAYER_STORE`, `MSOA_SYSTEM32`, `MSOA_OS_BUILD`) or left to
`.github/workflows/e2e-windows.yml`, which runs the suite on
Windows Server 2022 and on `windows-latest`, with both PowerShell 7 and Windows
PowerShell 5.1,
inspects a real `powershell.exe`, patches and reverts a real binary, writes and
removes a real registry layer, runs `cmd.exe` under a layer, and lowers the gate
of a real `.msix` package.

## Files

```
install.ps1              the installer
win/bin/msoa.ps1         entry point
win/bin/msoa.cmd         the shim Windows users type
win/lib/00-common.ps1    output, versions, paths, JSON, text files
win/lib/10-host.ps1      the host: version, build, release name, architecture, layers
win/lib/20-pe.ps1        PE reader/writer: header, imports, resource manifest, checksum
win/lib/30-manifest.ps1  the .exe manifest and the MSIX package
win/lib/40-analyze.ps1   analysis, verdicts, scan, inspect, compat (schema 1 JSON)
win/lib/50-translate.ps1 translate, install, run, revert, history, reports
win/lib/60-layer.ps1     the per-user compatibility layer store
win/lib/70-net.ps1       the one network layer, online, self-update
win/lib/90-cli.ps1       help, detect, hardware, doctor, uninstall, dispatch
win/tests/smoke.ps1      the test suite
win/tests/fixtures.ps1   PE and MSIX fixtures the tests build
data/win-builds.tsv      build number -> release name
```

## Limits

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
- **Nothing here is a licence check bypass.** MSoA does not remove activation,
  Store DRM or a publisher's own version check.
