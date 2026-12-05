<div align="center">

  <a href="#"><img alt="Apache License 2.0" src="https://img.shields.io/badge/Apache%20License%202.0-FFFFFF?logo=apache&logoColor=D22128"></a>
  <a href="#"><img alt="macOS" src="https://img.shields.io/badge/macOS-000000?logo=apple&logoColor=F0F0F0"></a>
  <a href="#"><img alt="macOS 10.13+" src="https://img.shields.io/badge/macOS-10.13%2B-4B4B4B?logo=apple&logoColor=white"></a>
  <a href="#windows-xp-and-later"><img alt="Windows XP+" src="https://img.shields.io/badge/Windows-XP%2B-0078D4?logo=windows&logoColor=F1F1F1"></a>
  <a href="#"><img alt="Bash 3.2" src="https://img.shields.io/badge/bash-3.2-4EAA25?logo=gnubash&logoColor=white"></a>
  <a href="#windows-xp-and-later"><img alt="PowerShell 2.0+" src="https://img.shields.io/badge/PowerShell-2.0%2B-5391FE?logo=powershell&logoColor=white"></a>
  <a href="#"><img alt="No dependencies" src="https://img.shields.io/badge/dependencies-none-brightgreen"></a>
  <a href="#"><img alt="No root" src="https://img.shields.io/badge/root-not%20required-success"></a>
  <a href="#"><img alt="CLI" src="https://img.shields.io/badge/interface-command%20line-blue"></a>
  <a href="#"><img alt="No VM" src="https://img.shields.io/badge/virtual%20machine-not%20required-lightgrey"></a>
  <a href="#"><img alt="PRs welcome" src="https://img.shields.io/badge/PRs-welcome-brightgreen?logo=github&logoColor=white"></a>

<h1>MSoA — More Support of Apps</h1>

<p><b>Run an app built for a newer macOS — or a newer Windows — on the system you actually have.</b></p>

<p>
  <a href="#install">Install</a> ·
  <a href="#quick-start">Quick start</a> ·
  <a href="#windows-xp-and-later">Windows</a> ·
  <a href="#msoa-05b--the-optimiser">Optimiser</a> ·
  <a href="https://huggingface.co/Ciao22/MSoA-0.5B">Model</a> ·
  <a href="https://huggingface.co/datasets/Ciao22/MSoA-bench">Benchmark results</a>
</p>

</div>

MSoA is a command line tool for macOS and Windows. Point it at a `.app`, `.dmg`,
`.zip`, `.pkg`, `.exe` or `.msix`, and it produces a copy of the app that can
pass the launch gate on your system — for example, an app that says *"requires
macOS 12"* on a Mac running macOS 10.15 Catalina, or *"requires Windows 11"* on a
PC running Windows 10.

It detects your macOS or Windows version automatically, works out what the app
really needs, lifts the version gate, rebinds third-party libraries you supply,
re-signs the bundle and tells you honestly when something cannot be fixed.

On Windows a gate is an MSIX `MinVersion`, an `.exe` manifest, or a version
check the app makes while it runs; the last one is answered with the
compatibility layer Windows already ships instead of an edit to the file. The
Windows commands are in [Windows XP and later](#windows-xp-and-later).

No virtual machine, no kernel extensions, no sudo, no administrator.

## At a glance

|  |  |
| --- | --- |
| **What it does** | takes a `.app`, `.dmg`, `.pkg`, `.exe` or `.msix` and makes a copy that launches on *your* macOS or Windows |
| **How** | reads the real requirement, lifts the version gate, rebinds libraries you supply, re-signs, re-packs |
| **Runs on** | macOS 10.13+ (bash 3.2) and Windows XP+ (PowerShell 2.0) |
| **Needs** | nothing: no Python, no dependencies, no root, no administrator, no VM |
| **Also ships** | MSoA-0.5B, a 785-parameter optimiser that picks the zip plan (see [the model](https://huggingface.co/Ciao22/MSoA-0.5B) and [its measured results](https://huggingface.co/datasets/Ciao22/MSoA-bench)) |

## Why MSoA in one line

Every other answer to 'this app needs a newer OS' changes the OS or pretends the
machine is something it is not. MSoA changes only the app - its version gates,
its libraries, its signature - and leaves the system, its updates and every
other app untouched. One app, one change, fully reversible, and honest when
something cannot be fixed.

## What makes MSoA different

- **Both gates, not one.** LaunchServices checks LSMinimumSystemVersion; dyld
  checks the Mach-O minos (deployment target). MSoA lowers both, in the main
  bundle and in every nested bundle, helper, XPC and framework. msoa revert
  restores them.
- **Honest about APIs.** It cannot add APIs your OS never had, and it says so:
  scan and inspect name the missing framework or symbol instead of shipping an
  app that crashes somewhere else.
- **Shim for the genuinely missing.** When a library is absent, MSoA builds a
  stand-in dylib that returns NULL, so the app launches and the one feature that
  needs it degrades instead of failing to start. --trace logs every call,
  --emit-source keeps the generated C for audit (.msoa-shim.json).
- **Carry bytes anywhere.** msoa convert moves a payload between zip, iso, dmg,
  exe and app on any host, with a real native macOS .app wrapper (Info.plist,
  PkgInfo, .icns, launcher) that expands and opens the payload via Launch
  Services. A single .exe payload is carried unchanged.
- **Hardware-aware.** Thins universal payloads to this Mac's slice, fans work
  out over the cores, packages with LZFSE, checks free space, detects Rosetta 2.
- **One network layer.** Retries, timeouts, a jsDelivr mirror, a conditional
  cache, offline mode and an optional GitHub token. msoa online shows what is
  actually reachable.
- **Apps and packs keep themselves current.** update picks the newest release
  whose minimum OS this Mac satisfies; sysupdate lowers framework-pack gates.
- **Windows too, from XP to 11.** A PowerShell port with no dependencies beyond
  the shell the machine already has, lowering MSIX and PE gates and using the
  compatibility layer Windows ships for runtime version checks.

## How it works

```mermaid
flowchart LR
    A["Input app<br/>.app .dmg .zip .pkg .exe .msix"] --> B["scan / inspect"]
    B --> C{"Version gate?"}
    C -->|"too high"| D["compat plan"]
    D --> E["translate"]
    E --> F["lower Info.plist + Mach-O minos"]
    F --> G["rebind libs"]
    G --> H["re-sign ad-hoc"]
    H --> I["install / run"]
    C -->|"ok"| I
    I --> J["revert restores originals"]
```

## Why MSoA, and not "just use a newer macOS"

The usual answer to an app that says *requires macOS 12* on a Mac running
Catalina is: install a newer macOS. On a Mac Apple no longer updates, that is not
an upgrade — it is a hobby project running on the machine you work on.

| Approach | What it costs you |
| --- | --- |
| A beta or developer seed | An unfinished OS, weekly churn, apps and drivers that stop working |
| OpenCore Legacy Patcher or a patched installer on an unsupported Mac | SIP and secure-boot settings changed, root-patched system volume, GPU/Wi-Fi/Bluetooth quirks, security updates become your job |
| Hackintosh or a virtual machine | A second OS to maintain, no real GPU acceleration, licensing questions |
| Upgrading a still-supported Mac for one app | A different set of apps and drivers breaks, and the upgrade is one-way |
| **MSoA** | One app is changed, signed ad-hoc and kept locally; the OS, its updates and every other app are untouched |

The risk is asymmetric. The app is the piece that is out of date on your machine;
your macOS is the part Apple still signs, patches and supports. MSoA changes the
app — its `LSMinimumSystemVersion`, its Mach-O deployment target, the libraries it
links — and leaves the system alone.

What that means in practice:

- **No unsupported OS.** Keep the newest macOS your Mac officially runs: security
  updates, drivers and firmware keep arriving.
- **No SIP changes, no root, no kexts.** Nothing is written into `/System` and
  `msoa` runs as your user.
- **One app at a time.** If a translation is wrong, the original file was never
  modified; `--replace` deletes it only after the new artifact verifies.
- **Reversible.** `msoa revert` restores the `Info.plist` gates and the Mach-O
  deployment targets it lowered.
- **Honest.** When the app needs an API your macOS never had, MSoA names it
  (`msoa scan`, `msoa inspect`) instead of handing you something that crashes
  somewhere else.

MSoA is not a way to install an OS your Mac does not support, and it does not
pretend an unsupported Mac is supported. It is a way to keep the OS Apple
supports and still run that one app.

## Requirements

- macOS 10.13 or newer. The code is Bash 3.2 compatible, so it runs on the
  `/bin/bash` that ships with macOS: no Homebrew, Python or Node runtime.
- `perl`, which ships with macOS, for the Mach-O `minos` patcher.
- Command Line Tools for `otool`, `lipo` and `install_name_tool`
  (`xcode-select --install`). Without them MSoA still translates, but skips
  dependency analysis and says so.
- `clang`, from those same Command Line Tools, only for `msoa shim` / `--shim`.
- No sudo, no SIP changes, no root access.

On Windows: Windows XP SP3 or anything after it — Vista, 7, 8, 8.1, 10, 11 —
with Windows PowerShell 2.0 or newer, which is the version each release already
has (XP needs the Windows Management Framework; 7 ships 2.0; 8 has 3.0; 8.1 has
4.0; 10 and 11 have 5.1). PowerShell 7 is used when it is installed. No
administrator, no Windows SDK (`makeappx` and `signtool` are only needed to
repack or sign an MSIX yourself). See
[Windows XP and later](#windows-xp-and-later) and
[win/README.md](win/README.md).

---

## Install

On macOS:

```sh
curl -fsSL https://raw.githubusercontent.com/ciao22king/MSoA/main/install.sh | bash
```

The installer picks `/usr/local` when it is writable and falls back to
`~/.local`, links `msoa` into `<prefix>/bin` and prints a `PATH` hint if needed.

At the end it asks one question — **train MSoA-0.5B on this Mac?** The optimiser
ships trained (785 parameters, 90.7% held-out accuracy), so *no* is a complete
answer: the published weights are downloaded from
[Hugging Face](https://huggingface.co/Ciao22/MSoA-0.5B), and the copy inside the
installer is kept when there is no network. Answering *y* re-measures
compression on this machine and refits the student, a few minutes with
`python3`. Piped installs (`curl ... | bash`) have no terminal, so they never
stop to ask and never block: they take the trained model.

```sh
./install.sh --no-train          # skip even the question
./install.sh --train             # train here, no question
MSOA_TRAIN=no ./install.sh       # the same, for scripts
```

On Windows, with the PowerShell that is already there:

```powershell
irm https://raw.githubusercontent.com/ciao22king/MSoA/main/install.ps1 | iex
```

It installs into `%LOCALAPPDATA%\MSoA`, puts `msoa.cmd` on the *user* `PATH`,
needs no administrator and writes nothing outside that prefix and that one
`PATH` entry (`-NoPath` skips it). `irm` itself is a PowerShell 3.0 alias, so on
Windows XP SP3 or a stock Windows 7 install from a checkout instead — the
installer runs on 2.0, and on XP that is the only form that can reach the files.

From a checkout:

```sh
git clone https://github.com/ciao22king/MSoA.git
cd MSoA
./install.sh --prefix "$HOME/.local"
```

or, on Windows:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

Then, on macOS:

```sh
msoa doctor
```

and on Windows:

```powershell
msoa version
msoa doctor
```

## Quick start

```sh
# 1. What does this app actually need?
msoa scan ~/Downloads/SomeApp.dmg

# 2. Translate it for this Mac
msoa translate ~/Downloads/SomeApp.dmg

# 3. Launch the translated copy
open ~/Applications/MSoA/SomeApp.app
```

`translate` writes to `~/Applications/MSoA` by default; use `--output DIR` to
choose somewhere else. The original file is never modified.

On Windows the same three steps are `msoa scan`, `msoa compat` and
`msoa install`, with `msoa run` for an unpackaged `.exe` that checks the
version while it runs — see [Windows XP and later](#windows-xp-and-later).

## Windows XP and later

The same philosophy, applied to the gates Windows actually has, lives in
[`win/`](win/README.md): a PowerShell port with no dependencies beyond the
Windows PowerShell the machine already has — 2.0 on XP SP3 and 7, 3.0 on 8,
4.0 on 8.1, 5.1 on 10 and 11 — and PowerShell 7 when it is installed.

```powershell
irm https://raw.githubusercontent.com/ciao22king/MSoA/main/install.ps1 | iex

msoa detect                               # this PC: build, release, architecture
msoa scan    ~\Downloads\SomeApp.msix     # can this PC install it?
msoa compat  ~\Downloads\SomeApp.msix     # what stands between it and this PC
msoa install ~\Downloads\SomeApp.msix     # lower the package gate, register it
msoa run "C:\Apps\Old\setup.exe"          # the compatibility layer it expects
```

It installs into `%LOCALAPPDATA%\MSoA` (no administrator), puts `msoa.cmd` on
the user `PATH`, and leaves the system alone: every change is in the app's own
folder or in one `HKCU` value, and every change has an undo (`msoa revert`,
`msoa unlayer`).

Windows has gates MSoA can lower and one it cannot:

| Gate | Can MSoA remove it? | How |
| --- | --- | --- |
| MSIX `TargetDeviceFamily MinVersion` | **Yes** — Windows refuses to install below it | `msoa translate` rewrites `AppxManifest.xml` (and says the package is now unsigned) |
| `.exe` manifest `requestedExecutionLevel` | **Yes** | `msoa translate --as-invoker` |
| `.exe` manifest `maxversiontested`, PE header versions | **Partly** — informational, read by installers | `msoa translate` lowers them to the target build |
| An unpackaged `.exe` that checks the Windows version at runtime | **No: it is not declarative** | `msoa run` / `msoa layer` make it see the Windows it expects |

The last row is the interesting one: *"this program requires Windows 11"* is
decided while the app runs, from the OS itself, so no edit to the file changes
the answer. What changes it is the compatibility layer Windows already ships —
the same value *"Run this program in compatibility mode"* writes into
`HKCU\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers`.
`msoa layer` records it, `msoa unlayer` removes it, and `msoa run` applies it to
a single launch with no registry write at all.

A layer can only report an **older** Windows than the one running. No supported
mechanism makes an app believe it is on a newer one, so MSoA says "this cannot be
fixed here" instead of producing something that crashes later.

```powershell
msoa layers                                       # what each layer reports
msoa layer  "C:\Apps\Old\setup.exe" --layer WIN7RTM   # every launch
msoa unlayer "C:\Apps\Old\setup.exe"                 # undo it
```

Both ends of the range start at Windows XP: `msoa layers` starts at `WINXPSP3`
(5.1.2600), an `.exe` header can be lowered back to a 5.1 or 6.x version
(`msoa translate app.exe --target 7600` writes 6.1), and the port itself runs on
XP SP3 with PowerShell 2.0 and on every Windows after it, up to 11. An MSIX gate
is a Windows 10 thing, so packages live between build 10240 and the newest one,
and a package still has to be registered on Windows 10 or 11.

What differs per host is under the commands, not in them: `msoa doctor` prints
which backend the machine got — `json` is `cmdlet` from PowerShell 3.0 on and
`builtin` on 2.0, `http` is `invoke-webrequest` or `webrequest`, and `archives`
is `zipfile` where .NET 4.5 is installed and `shell` on XP, where Explorer reads
the package. The network needs TLS 1.2, which XP cannot have, so on XP the local
commands and a checkout install work and GitHub does not — [win/README.md](win/README.md#limits)
says so plainly.

### Commands on Windows

The same habits carry over, with the command names kept identical to the macOS
side so one manual covers both:

| Command | What it does |
| --- | --- |
| `msoa detect` | This PC's Windows version, build, release name, architecture, elevation |
| `msoa hardware` | CPU, memory, and how translation is tuned for this PC |
| `msoa doctor` | Check everything MSoA needs, including the layer store and the network |
| `msoa scan <app>` | Read-only report and a verdict |
| `msoa inspect <app>` | Full report: PE header, imports, manifest, package identity |
| `msoa compat <app>` | The plan, item by item, and the command that does it (`--json` for scripts) |
| `msoa translate <app>` | Produce a copy Windows accepts on this PC |
| `msoa install <app>` | Translate, then register the result (packages) |
| `msoa run <app>` | Start it with the compatibility layer it expects, writing nothing |
| `msoa layer <app> --layer NAME` | Record a per-user layer; `msoa layers` lists them, `msoa unlayer` undoes it |
| `msoa revert <folder>` | Undo a translation from its `.msoa-orig` backup |
| `msoa history` | Past translations, their result and what they changed |
| `msoa online` | Check the network MSoA uses: GitHub, the build table, the mirror (`--json`, `--strict`) |
| `msoa self-update` | Install the latest GitHub release (`--dry-run` shows which) |
| `msoa optimize <path>` | Profile the payload, pick the zip plan with MSoA-0.5B, pack and verify it |
| `msoa uninstall [--purge]` | Remove MSoA from this user |

Short aliases exist so a habit carries over: `plan` → `compat`, `patch` →
`translate`, `net` and `status` → `online`, `hw` → `hardware`, `info` →
`version`, and a path as the first word means `compat`: `msoa SomeApp.msix`.

`translate` takes `--target <build|version>` (a build like `19045`, or a full
version), `--output`, `--as-invoker` for an `.exe` that demands administrator,
`--manifest-os` for the Windows the app claims it was built for, `--layer` to
leave a layer on the copy, `--replace`, `--dry-run` and `--no-pack` for an
MSIX.

The port answers with the same words the macOS side uses — `ready`,
`translatable`, `missing-dependencies`, `blocked`, `no-declared-gate` — prints
the same schema-1 JSON from `msoa compat --json`, and checks the same network
with `msoa online`. Its build table covers Windows 10 1507 (10240) through
Windows 11 25H2 (26200), and a build number decides whether the PC is reported
as Windows 10 or Windows 11, because the registry still says "Windows 10" on
Windows 11.

### MSoA-0.5B on Windows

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
drift apart silently.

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

The port is tested twice: a 297-check suite that runs on Windows, Linux and
macOS, and an end-to-end job on `windows-2022` and `windows-latest` with both
PowerShell 7 and Windows PowerShell 5.1, which inspects a real binary, patches
and reverts it byte-for-byte, writes and removes a real registry layer, runs
`cmd.exe` under a layer and lowers the gate of a real `.msix` package.
[The full Windows documentation](win/README.md) covers the options, the layers,
the JSON and the troubleshooting table.

## Commands on macOS

| Command | What it does |
| --- | --- |
| `msoa detect` | Show this Mac's macOS version, codename, architecture, SIP, Rosetta |
| `msoa hardware` | The detected machine and how translation is tuned for it |
| `msoa doctor` | Check every tool MSoA needs (ditto, codesign, hdiutil, otool, PlistBuddy…) |
| `msoa scan <input>` | Read-only compatibility report and a verdict |
| `msoa compat <input>` | What it would exactly take to run here — gate, absent frameworks, missing dylibs — plus the command that does it (`--json` for scripts) |
| `msoa inspect <input>` | Full report: bundles, Mach-O payloads, min OS, SDK, dependencies |
| `msoa translate <input>` | Produce a translated copy |
| `msoa install <input>` | **The whole job in one command**: lower the gates, fetch missing frameworks, optimise for this Mac, install into `/Applications`, drop the installer (`--keep-source` keeps it) and put an icon on the Desktop (`--no-desktop` skips it) |
| `msoa run <input>` | Translate, optimise for this Mac and launch |
| `msoa convert <input> -e <ext>` | Carry the bytes to another container (`zip`, `iso`, `dmg`, `exe`, `app`) on any host; patches nothing |
| `msoa update <app\|name>` | Update an app to its newest version this macOS can run (also `msoa App.app --update`) |
| `msoa update-all` | The same for every app MSoA has translated |
| `msoa sysupdate` | Refresh the compatibility table and adapt the framework packs to this macOS |
| `msoa online` | Check the network MSoA uses: GitHub, the table, the mirror and every app's update feed (`--json` for scripts) |
| `msoa revert <app>` | Undo a translation, restoring the original `Info.plist` files |
| `msoa history` | Past translations and where their reports live |
| `msoa frameworks` | Where MSoA looks for replacement frameworks |
| `msoa shim <app>` | Stub the system libraries this macOS lacks so the app starts (`revert-shim` undoes it) |
| `msoa --selfupdate` | Install the newest GitHub release (also `msoa self-update`) |
| `msoa version` | Print the installed version, which is the release tag |
| `msoa uninstall [--purge]` | Remove MSoA |

### translate options

```
--target <version>     Gate the app at this macOS version instead of the current one
--format app|dmg|auto  Rebuild the result as .app or .dmg (default: like the input)
--output, -o <dir>     Where to write the result
--frameworks <dir>     Extra directory with replacement frameworks/dylibs
--fetch / --no-fetch   When a third-party framework is missing: use a build
                       already on this Mac (Homebrew, MacPorts,
                       MSOA_LIBRARY_PATH), else fetch an open-source release,
                       adapt it to this macOS and add it to ~/.msoa/frameworks;
                       if nothing downloads, name the open-source projects to
                       build from (install does this)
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
--force, -f            Replace an existing output
--dry-run, -n          Analyse and report, write nothing
--no-sign              Do not re-sign ad-hoc (the app probably will not launch)
--keep-quarantine      Leave the com.apple.quarantine attribute in place
--strict               Fail on unresolved dependencies or a failed signature
--shim                 Stub the system libraries this macOS lacks (see the shim section)
```

### One command does everything

`msoa install` is the everyday path. It lowers both launch gates, fetches the
third-party frameworks the app is missing, optimises the bundle for this Mac,
puts it in `/Applications` (or `~/Applications` when `/Applications` is not
writable), removes the installer and leaves an icon on the Desktop, in one run:

```sh
msoa install ~/Downloads/SomeApp-12.dmg
# -> /Applications/SomeApp.app, optimised for this Mac, installer gone
# -> ~/Desktop/SomeApp (MSoA).app, same icon as the app
```

Missing frameworks are satisfied in four steps, cheapest first. The bundle is
checked first — many packages ship their own — then the Mac itself: Homebrew,
MacPorts, `--frameworks` and `MSOA_LIBRARY_PATH` are searched for a compatible
build, which needs no network at all. Only then is the web used: the project's
GitHub releases first (that is where open-source projects publish ready-made
builds), then a general search. A library is accepted only when it is the right
one with a slice for this Mac; its deployment target is lowered to this macOS,
it is signed ad hoc, put in `~/.msoa/frameworks` and rebound into the app. When
nothing can be downloaded, `install` says so and names the open-source projects
that build the library, or calls it vendor-only so you know a replacement app is
the way forward. `--no-fetch` turns the whole lookup off; `--no-desktop` leaves
the Desktop untouched.

The individual steps stay available when you want to look before you leap:
`msoa scan` first, `msoa translate` with `--optimize` and `--replace` by hand,
or `--no-optimize` to keep universal payloads.

### One artifact at a time

By default the original stays where it is, so a failed translation can never
cost you the download. Pass `--replace` to keep only the translated artifact:

```sh
msoa translate ~/Downloads/SomeApp-12.dmg --replace
# writes ~/Applications/MSoA/SomeApp-macOS-10.15.7.dmg and deletes SomeApp-12.dmg

msoa install ~/Downloads/SomeApp-12.dmg
# writes /Applications/SomeApp.app and deletes SomeApp-12.dmg
```

Replacement happens **after** the new artifact is built and verified, is refused
for system paths, for the output itself, and for anything that contains the
output. It never runs with `--no-sign`, or when the translated bundle fails
`codesign --verify`: in that case the original stays and MSoA says why.
`--keep-source` turns replacement off again.

## MSoA-0.5B — the optimiser

Model card, weights and the measured dataset: [Ciao22/MSoA-0.5B](https://huggingface.co/Ciao22/MSoA-0.5B)
on Hugging Face. `tools/publish-hf.sh` republishes them from this tree.

`msoa optimize` is the part of MSoA that decides instead of asking. Say what you
want, in a command or in a sentence:

```sh
msoa optimize build/
msoa "compress this folder as much as possible"
msoa optimize ~/Downloads/SomeApp.app --goal speed
```

The verb is what activates it: `optimize`, `optimise`, `ai`, `compress`, `slim`,
`shrink`, `reduce`, `speed up`, `make it smaller` — as a command or anywhere in
the sentence. The objective is read from the same words: *speed* for `fast`,
`quick`, `speed up`; *size* for `small`, `smaller`, `compress`, `size`; otherwise
*balanced*.

Then it does five things:

1. **Profiles the payload** — kind, bytes, files, the ratio of printable text in a
   64 KiB stratified sample (sixteen 4 KiB windows spread over the payload, or
   one middle window from sixteen files of a tree), and how well that sample
   already compresses with `gzip -9`. A ratio near 1.0 means it is already
   compressed.
2. **Scores every plan** — store, deflate 1, deflate 6, deflate 9, and bzip2 when
   the local `zip` supports it — with its distilled model, and prints the ranking.
3. **Runs the winner**, without asking twice.
4. **Verifies** the archive with `unzip -t` before calling it done.
5. **Reports** the bytes before and after, the time, and the ratio.

```
MSoA-0.5B
  target         build/
  payload        dir, 124.0 KB, 30 files
  objective      size
  profile        text 1.0000 / gzip 0.1318 / cores 2
  model          student.tsv, 785 parameters, 30 -> 16 -> 16 -> 1

Candidate plans, best first
    5.8097  level 9 bzip2
    4.5250  level 9 deflate
    3.5281  level 6 deflate
    3.1810  level 1 deflate
    1.8775  level 0 store

Packing with the chosen plan
  [ok] wrote /tmp/msoa-ai-out.bGxFdz/ex-optimized.zip
  size           4.4 KB (was 124.0 KB)
  time           6 ms
  verified       unzip -t passed
```

The same payload of random bytes, asked for speed, ranks `store` first and
reports 98% of the original: the model learned that deflate only adds overhead
to data that is already incompressible.

### What actually runs, and what does not

The name is the model card, not a lie told quickly: `data/ai/msoa-0.5b.json`
describes the 0.5B teacher (498,291,200 parameters, 21 layers, 1280 hidden,
32000 vocabulary, SwiGLU + RoPE), the optimisation transcripts it would be
fine-tuned on and the hardware that takes (8×H100, ~60 GPU-hours).

**No 0.5B weights are in this repository**, and the runtime does not pretend to
run them: a 0.5B checkpoint is about a gigabyte, which does not belong in an
install that has to work on macOS 10.13. What ships is the decision distilled
out of it — a 30 → 16 → 16 → 1 tanh network, **785 parameters**, scored by
`lib/msoa/ai/score.awk` in POSIX awk, so it needs no Python, no Node and no
downloads. `tests/ai.sh` proves the awk scorer and the Python trainer pick the
same plan, value by value.

The student is trained, not hand-written:

- `lib/msoa/ai/dataset.py` runs real `zip` at every level on **54 payloads**
  (text, source, binary, skewed, mixed, zero-filled; files and directory trees;
  16 KiB to 4 MiB), measures the bytes it really wrote, and labels each plan
  with the utility of the objective. Time is a **calibrated cost model** — the
  throughput of each plan measured at 4 MiB and scaled linearly — because
  timing a 64 KiB payload measures `zip`'s startup noise, and that made the same
  payload choose different plans on different runs.
- `lib/msoa/ai/train.py` fits the network with RankNet over the measured order,
  plus a target margin and weight decay so the winner's logit does not run to
  the horizon (an unregularised ranker memorised the training payloads).
- The reported number is **5-fold cross-validation by payload**: every group is
  predicted by a model that never saw that payload.

On the shipped dataset: **90.7% of 162 payload/objective groups get exactly the
best plan out-of-fold**, 93.8% within 2% utility, with a mean regret of 0.008.
Fitted on everything (what ships) it is 97.5% exact. The remaining misses are
near-degenerate cases — zero-filled payloads where every deflate level writes
the same 4,200 bytes — where "which is best" is decided by measurement noise
rather than by a rule.

```sh
msoa ai --pull           # download the trained model from Hugging Face
msoa ai --train          # rebuild the dataset from measured runs and retrain
```

### Reading the web when the payload is new

When the model has never seen the kind of thing in front of it, it can go and
read how to do it, using `curl` through MSoA's one network layer (retries,
mirror, cache, offline):

```sh
msoa ai --learn "how to make a dmg smaller"
msoa ai --learn "optimize a zip without recompressing" --fetch
msoa ai -k                     # what it has learned so far
msoa optimize App.app --web    # research while deciding, without leaving a note
```

`--learn` searches DuckDuckGo (HTML, then lite, then Wikipedia's API), parses
the result markup, unwraps the redirects, saves a note in
`~/Library/Application Support/MSoA/ai/knowledge/`, and with `--fetch` also
reads the top page and keeps a text extract. Offline, it says so and falls back
to the built-in knowledge base (`data/ai/recipes.tsv`), which is what gets printed
next to the chosen plan either way.

### How the objective is measured

Both objectives are **log gains**, not fractions of a fixed scale:

| objective | utility |
| --- | --- |
| `size` | `ln(payload / archive) + 0.02 · ln(slowest / this)` |
| `speed` | `ln(slowest / this) + 0.25 · ln(payload / archive)` |
| `balanced` | `0.5 · ln(payload / archive) + 0.5 · ln(slowest / this)` |

The second term is a sanity bound, not a competing objective. At 0.10 (the
first attempt) "size" preferred a 9% larger archive because it was 3 ms faster;
at 0.25 "speed" cannot hand back a 50× larger archive to save milliseconds.

### What it earns: `msoa bench`

The formula above is also the benchmark. `msoa bench` generates twelve payloads
— six shapes, each as one file and as a twenty-file tree — measures every plan
this Mac can run on each of them, and scores the plan the model picks against
the best one measured here:

```
  case         objective chosen     best         bytes        regret
  text-file    size   9 bzip2    9 bzip2      377          0.0000
  source-file  speed  0 store    1 deflate    63282        0.4109
  mixed-file   size   9 deflate  9 deflate    263608       0.0000
  ...
  size      exact 6/12   mean regret 0.0024   mean size +0.2%   worst +2.8%
  speed     exact 6/12   mean regret 0.2006   mean size +136.8%   worst +728.7%
  balanced  exact 5/12   mean regret 0.0954   mean size +24.5%   worst +98.0%
```

`regret` is utility given up against the measured best, so a row is a result and
not a vote: nothing in the table was written down in advance. `--json` prints
the record (payload digest, profile, chosen plan, best plan, bytes, milliseconds
per row), and the Windows build produces the same record for the same bytes —
`tests/bench.sh` fails if the two disagree on a single decision.

The numbers are published, including the parts the model gets wrong:
[`Ciao22/MSoA-bench`](https://huggingface.co/datasets/Ciao22/MSoA-bench). On
this machine `size` is optimal or within 3% everywhere, and `speed` is where it
loses — on `source-file` it stores a payload that `1 deflate` halves, to save a
couple of milliseconds.

### Limits, stated plainly

- The optimiser picks between **container plans** (how the bytes are packed). It
  does not rewrite Mach-O slices: for that, `msoa translate --optimize` and
  `msoa install` already thin universal payloads for this Mac.
- `.dmg` plans (UDZO/ULFO) need `hdiutil` and therefore macOS; on Linux the
  planner still ranks them but `msoa convert` is the tool that writes them.
- The Windows port has the same optimiser (`win/lib/85-ai.ps1`, `msoa optimize`
  / `msoa ai`), the same model file and the same scorer. `msoa bench` runs there
  too, and the test suite compares the plan each build chooses.
- Accuracy is measured on the payload shapes in the dataset. A payload nothing
  like them (a 200 GB sparse disk image) gets a principled guess, which is why
  the ranking is always printed before anything is packed.

## Carrying an app to another OS (`msoa convert`)

`translate` patches an app so it launches here. `convert` does the opposite:
it carries the bytes from one container to another so an artifact built on one
OS opens on the other — a `.dmg` built on Windows, an `.exe` built on a Mac —
and it never patches, lowers or signs anything.

```sh
msoa convert MyApp.app -e dmg       # mountable on a Mac, built anywhere
msoa convert MyApp.app -e exe       # PE32 stub with the payload as a zip overlay
msoa convert setup.exe -e zip       # the payload back out
msoa convert image.iso -e app       # unwrap the bundle inside
msoa convert setup.exe -e app       # a native macOS bundle around it
```

The flag is `-e` (`--to`, `--ext` and `--format` mean the same), the target
is one of `zip`, `iso`, `dmg`, `exe` or `app`, and the payload always travels
as a zip. A `.dmg` made outside macOS is ISO9660 content with a `.dmg`
extension, which is why it mounts on a Mac; an `.exe` made outside Windows is
a minimal valid PE32 with the payload appended as a zip overlay, which any
unzip that ignores the prefix — or `msoa convert app.exe -e zip` — recovers.
`--output DIR` chooses where the wrapper lands, `--force` replaces an existing
one and `--dry-run` prints the plan without writing anything. Unlike every
other command that touches an app, `convert` runs on any host.

The wrappers are made to look native on the system they land on, rather than
like files moved from somewhere else:

- A payload that already is a macOS `.app` is carried as that `.app`.
- Anything else, when you ask for `-e app`, becomes a **real macOS bundle**:
  `Contents/Info.plist` with a bundle identifier and a version, `PkgInfo`, a
  `.icns` icon (`data/AppIcon.icns`) and `Contents/MacOS/launcher`. Finder
  shows an icon and a name, and double-clicking expands `Payload.zip` into
  `~/Library/Application Support/MSoA/Wrappers/<name>` and opens what it
  finds with Launch Services — a `.app`, a `.dmg`, or the single file. If it
  finds a Windows `.exe` it says so with a native alert instead of failing
  silently.
- A payload that already is a single Windows `.exe` is carried **unchanged**,
  so the result is the real executable and runs natively, with no stub in
  front of it. Only a payload with no runnable executable gets the PE32 stub
  and its zip overlay.

That is what makes `msoa convert setup.exe -e app` produce something that
looks and behaves like a Mac app, and `msoa convert MyApp.app -e exe` hand a
Windows user the real program when one is inside.

## Updating apps and packs

Three commands keep a translated library current once it is installed.

```sh
msoa --update "Some App"              # newest version, translated, in place
msoa "/Applications/Some App.app" --update   # the same thing
msoa --update-all                     # every app MSoA has translated
msoa --sysupdate                      # table + framework packs
```

`update` reads the app's own `SUFeedURL` (Sparkle, which most Mac apps publish),
takes the **highest release whose `sparkle:minimumSystemVersion` this macOS
satisfies**, downloads it, translates it and swaps it in. Releases that ask for
a newer macOS are skipped rather than half-translated. With `--check` it reads
the feed and stops: it reports whether something newer exists, downloads
nothing and touches nothing, which is the cheapest way to answer "am I behind?". The new build is prepared
beside the old one and only moved into place after it verifies, so a failed
update leaves the installed app untouched. An app without a feed is reported as
such — MSoA does not guess where a download lives; download it and run
`msoa install`.
`update-all` walks the registry at `~/Library/Application Support/MSoA/apps.tsv`
(everything `install`/`translate` has produced, plus bundles still carrying a
`.msoa-manifest`), continues past an app that fails, and ends with a summary.

`sysupdate` refreshes the framework compatibility table from the MSoA repository
and then walks the framework packs: every library whose deployment target
(`minos`) is newer than this macOS gets its gate lowered with the same patcher
`translate` uses, a backup `*.msoa-orig`, and an ad-hoc signature so the copy
still loads. Libraries without a slice for this Mac are reported, not patched.
It never touches `/System` or Apple's own frameworks — only the packs you put in
`~/.msoa/frameworks` (or pass with `--frameworks`).

`update` and `update-all` accept `--check` (read the feed, install nothing) and
`--dry-run` (show the whole plan); `sysupdate` accepts `--dry-run`.

### The network: one layer, and how to see it

Every request MSoA makes — the GitHub release API, the compatibility table,
Sparkle appcasts, an app's installer — goes through one layer
(`lib/msoa/05-net.sh`) instead of each command calling `curl` its own way:

- **Retries and timeouts.** A connect timeout and a total timeout, with retries,
  so one bad Wi-Fi minute does not fail an update. `MSOA_NET_TIMEOUT` (default
  30s) and `MSOA_NET_RETRIES` (default 2) tune them.
- **A real User-Agent**, because the GitHub API rejects requests without one.
- **An optional GitHub token.** Anonymous API calls are limited to 60 per hour
  per IP, which a shared network or a CI runner can exhaust. Set
  `MSOA_GITHUB_TOKEN` (or `GITHUB_TOKEN`) and the request is authenticated. The
  token is sent as a header and never printed, logged or written down.
- **A mirror.** `raw.githubusercontent.com` content also exists on the jsDelivr
  CDN (`cdn.jsdelivr.net/gh/…`), which is used when the raw host does not
  answer. `MSOA_MIRROR=off` turns that off.
- **A conditional cache.** The compatibility table is fetched with
  `If-None-Match`, so a repeated `msoa sysupdate` costs a `304` instead of a
  download, and the last good copy is used when the network is down
  (`MSOA_CACHE_TTL`, default 300s). Library searches are cached too, for longer
  (`MSOA_SEARCH_TTL`, default one day), so the second app that needs the same
  framework costs no request at all.
- **Offline mode.** `MSOA_OFFLINE=1` makes every request fail immediately and
  honestly instead of stalling.

When something does not arrive, ask the layer what it sees:

```sh
msoa online                 # every endpoint, its status and how long it took
msoa online --strict        # exit 1 if one of them failed (good in a script)
msoa online --json          # schema 1, for a wrapper or a bug report
msoa online --no-feeds      # only the endpoints MSoA itself uses
```

The report covers GitHub's release API, the compatibility table, its CDN
mirror, and the Sparkle feed of every app MSoA has translated — so a feed that
moved is visible before an update fails on it. Nothing is downloaded or changed.

## Versions and releases

The CLI carries no version number. `install.sh` records the release tag it
installed in `<prefix>/share/msoa/VERSION` and `msoa version` reads it; a plain
git checkout has no tag, so it reports `dev`. The number lives where it belongs,
in the GitHub release tag (`v1.2.3`), and nothing is bumped until a release is
published.

```sh
msoa --selfupdate             # install the latest release
msoa --selfupdate --dry-run   # show what would be installed
```

`--selfupdate` asks GitHub for `releases/latest`, compares that tag with the
installed one and reinstalls it through the same `install.sh`. When the
repository has no release yet it falls back to the `main` branch and says so.

## How translation works

`msoa translate` runs a fixed pipeline and logs every step to a report in
`~/Library/Application Support/MSoA/reports`:

1. **Stage the input.** A `.dmg` is mounted read-only with `hdiutil`; `.zip` is
   expanded with `ditto`; `.pkg` is expanded with `pkgutil --expand-full`. The
   app bundle inside is located.
2. **Analyse.** `Info.plist`, `LSMinimumSystemVersion`, the executable's
   `LC_BUILD_VERSION` (`minos`/`sdk`), architectures, every Mach-O payload and
   every linked library.
3. **Check the architecture.** A binary with no slice for your Mac cannot be
   translated. On Apple Silicon, x86_64-only apps are accepted when Rosetta 2
   is installed.
4. **Copy.** The bundle is copied with `ditto`, so the original stays untouched.
5. **Lower the gates.** There are two, and both have to go:
   - `LSMinimumSystemVersion`, which LaunchServices checks, is set to your macOS
     version in the main bundle and in every nested bundle (helpers, `.appex`,
     `.xpc`, embedded frameworks); `LSMinimumSystemVersionByArchitecture` is
     removed. The original plist is kept as `Info.plist.msoa-orig`.
   - The Mach-O `minos` (deployment target), which dyld checks before running
     anything, is lowered in every executable, dylib and framework with
     `lib/msoa/macho-minos.pl` (32/64-bit, both endiannesses, universal
     binaries). The original values are recorded in `Contents/.msoa-manifest`.

   `msoa revert` restores both.
6. **Repair dependencies.** Third-party libraries the app links but this Mac
   does not have are looked up in the framework packs, copied into
   `Contents/Frameworks`, and the load commands are rewritten with
   `install_name_tool` to point at the copy that travels with the app.
7. **Re-sign, verify, clean up.** Every Mach-O payload, nested bundle and the
   outer bundle are signed ad-hoc (`codesign --force --sign -`), because
   modifying a bundle invalidates its signature. The quarantine flag is cleared,
   `codesign --verify --deep --strict` confirms the result, and the app is
   registered with LaunchServices.
8. **Packaging.** With `--format dmg` — the default when the input is a `.dmg` —
   the translated bundle is rebuilt as `<App>-macOS-<version>.dmg` with
   `hdiutil create -fs HFS+` (LZFSE `ULFO`, `UDZO` fallback), including the
   conventional `/Applications` symlink, and the image is checked with
   `hdiutil verify`.
   With `--replace` the original, higher-version file is deleted only after the
   new artifact exists and verifies, so exactly one artifact is left.

The whole run is summarised in the terminal and in the report file.

## Hardware awareness

MSoA reads the machine it runs on instead of assuming: model, chip, logical
cores, memory, GPU and Metal support, free space on the working volume, the CPU
feature set and whether Rosetta 2 is installed.

```sh
msoa hardware
```

What that changes during a translation:

- **Workers.** Patching, signing and verification fan out over the available
  cores (one worker per core, capped at 8). `--jobs N` overrides it.
- **Thinning.** `lipo -thin` drops the architectures this Mac cannot run,
  turning a universal binary into a single-slice app: smaller, faster to sign,
  less for dyld to map. `install` and `run` do it automatically; `translate`
  needs `--optimize`, and `--no-optimize` turns it off anywhere.
- **Packaging.** Disk images are built with LZFSE (`ULFO`), which is faster than
  zlib on every Mac that supports it, with `UDZO` as the fallback.
- **Disk space.** Before copying, the free space on the working volume is checked
  and MSoA warns when roughly 3× the app size is not available.
- **Honest hardware notes.** `scan` and `inspect` warn when an app links Metal on
  a Mac whose GPU does not report Metal support, or when it ships an `x86_64h`
  slice and the CPU reports no AVX2.

Everything the probes return can be overridden for testing through
`MSOA_HW_MODEL`, `MSOA_HW_CHIP`, `MSOA_HW_CORES`, `MSOA_HW_RAM_BYTES`,
`MSOA_HW_GPU`, `MSOA_HW_METAL`, `MSOA_HW_AVX2`, `MSOA_HW_DISK_FREE_KB`
and `MSOAg_JOBS`.

`MSOA_LIBRARY_PATH` (colon-separated directories) is where the dependency
lookup looks before it downloads anything; `MSOA_GITHUB_TOKEN` lifts the
anonymous rate limit on the release search.

## Framework packs

Some apps link libraries Apple never shipped with your macOS — Sparkle builds
for newer SDKs, custom dylibs, backported frameworks. `msoa install` and `msoa
translate --fetch` find them: a build already on this Mac, else an open-source
release, adapted to this macOS. You can still supply your own, and that always
wins over a download.

```sh
mkdir -p ~/.msoa/frameworks
# accepted layouts:
#   ~/.msoa/frameworks/Sparkle.framework/Versions/A/Sparkle
#   ~/.msoa/frameworks/libfoo.1.dylib
#   ~/.msoa/frameworks/12.0/...   (subdirectories are searched too)

msoa translate SomeApp.app --frameworks ~/my-backports
```

`MSOA_LIBRARY_PATH` (colon-separated directories) adds your own folders to the
same search, so a library kept next to your other builds is picked up without a
download. `--no-fetch` then keeps the run on what is already on this Mac.

Use `msoa scan` first: it lists exactly which libraries are missing.

## Planning a rescue before touching anything (`msoa compat`)

`msoa scan` gives a verdict. `msoa compat` gives the plan behind it: it reads the
bundle once, sorts every dependency into *installed*, *inside the bundle*,
*absent system library the shim can stand in for* and *missing third-party dylib
that needs a pack*, and names the command that carries the plan out.

```sh
msoa compat /Applications/SomeApp.app
msoa compat ~/Downloads/SomeApp.dmg --json
```

The verdicts are the words `msoa scan` already uses, plus one:
`translatable-with-shim` means the version gate is patchable but a system
library is genuinely absent, so a stub is the only way in.

`--json` prints schema 1 and nothing else — app, host, requires, architectures,
gate, frameworks[], libraries[], verdict, plan[] and command — so a wrapper or a
support script does not have to parse prose:

```json
{ "schema": 1, "verdict": "translatable-with-shim",
  "gate": { "needsPatch": true, "required": "12.0", "host": "10.15.7" },
  "frameworks": [ { "name": "Charts", "minimum": "13.0", "present": false, "shim": true } ],
  "plan": ["translate", "shim"],
  "command": "msoa translate 'SomeApp.app' --shim" }
```

## Forcing an app onto the APIs your macOS has (shim)

When an app links a system library your macOS never shipped, dyld stops before
`main()`: `Library not loaded: /System/Library/Frameworks/Charts.framework/…`.
Lowering the deployment target cannot help — the library is not there.

`msoa shim` is the blunt answer. For every missing library it builds a stand-in
dylib that takes over that library's role in the load commands, exporting the
symbols the app asks for as stubs that return NULL. It rewrites those load
commands to `@rpath`, adds the frameworks rpath and re-signs the bundle.

```sh
msoa shim /Applications/SomeApp.app --dry-run   # what would be stubbed
msoa shim /Applications/SomeApp.app            # build the stubs, re-sign
msoa revert-shim /Applications/SomeApp.app     # put the original links back
```

`msoa translate … --shim` does the same inside a translation, before signing, and
`msoa shim` works on whatever MSoA already installed. The app then launches: code
paths that never touch the missing API work, the ones that do get a null result.

Every stubbed library and symbol is printed and recorded in
`Contents/.msoa-shim`, and nothing is stubbed silently. This is **not a
backport**: Apple's implementation is not there, so a feature that depends on it
stays broken — usually an empty screen, sometimes a crash on that one path. It
turns "refuses to launch" into "launches, this feature missing", and nothing
more.
### Seeing what the stubs are asked for (`--trace`)

A stub that returns NULL says nothing about which part of the missing API the app
actually reached. Built with `--trace`, each stub reports the call:

```sh
msoa shim /Applications/SomeApp.app --trace --emit-source ~/Desktop/msoa-src
MSOA_SHIM_LOG=~/Desktop/msoa-shim.log open /Applications/SomeApp.app
cat ~/Desktop/msoa-shim.log        # library<TAB>symbol, one line per call
```

Without `MSOA_SHIM_LOG` a traced stub costs one `getenv()` per call and prints
nothing. The log is the difference between "some feature is broken" and
"`_SCStreamCreate` was called 41 times, so it is the capture path that needs a
real implementation".

### Auditing the stubs (`--emit-source`, `.msoa-shim.json`)

`--emit-source DIR` keeps the generated C — one file per stub — plus an
`index.tsv` of library, stub file and symbol count, so a stub can be read
instead of trusted. Every shimmed bundle also carries
`Contents/.msoa-shim.json` (schema 1): the libraries replaced, the symbols
exported, the architecture, the minos, and whether verification passed.

`msoa shim` checks its own work before returning: it plans the patched bundle a
second time and warns loudly if a load command still points at a library this
macOS lacks. `revert-shim` removes both manifests and the stub dylibs.

## Version support

MSoA does not map one version to another — it removes the gate and reports the
truth about the rest. The same build runs on every macOS that `/bin/bash`
supports, which covers macOS 10.13 High Sierra and newer, including Catalina,
Big Sur, Monterey, Ventura, Sonoma, Sequoia and Tahoe.

| Your macOS | Can open an app gated at a newer release? | What may still stop it |
| --- | --- | --- |
| 10.15 Catalina | Yes, gate 11–15+ is lifted | Missing system frameworks/APIs, arm64-only builds |
| 11 Big Sur | Yes | APIs added in 12+, arm64-only builds on Intel |
| 12 Monterey | Yes | APIs added in 13+ |
| 13 Ventura | Yes | APIs added in 14+ |
| 14+ Sonoma | Yes | Usually already supported by the app |

Apple Silicon and Intel are handled separately: an arm64-only app cannot run on
an Intel Mac, and an x86_64-only app on Apple Silicon needs Rosetta 2
(`softwareupdate --install-rosetta`).

The Windows port runs on Windows XP SP3 through Windows 11, on x64, x86 and
arm64 where the release has them. Its gates are different, so its answers are
too: an MSIX package's `MinVersion` is a real gate and is lowered, an arm64
binary still needs an arm64 PC, and an unpackaged `.exe` is reached with a
compatibility layer rather than a patch. The details, including what each
verdict means and what an XP machine cannot reach, are in
[win/README.md](win/README.md).

## Limits — read this before opening an issue

MSoA is honest about what translation can and cannot do. These are the macOS
limits; the Windows ones are different — a newer Windows cannot be simulated, an
arm64 binary still needs an arm64 PC, and a patched `.exe` stops being signed —
and are under [Limits in win/README.md](win/README.md#limits).

- **It cannot add APIs your macOS never had.** If an app calls a framework that
  first shipped in macOS 12 (SwiftUI 2, ScreenCaptureKit, Charts, AppIntents…)
  the gates will open and the app may still crash on launch or later with
  `Symbol not found`. `msoa scan` reports system frameworks this Mac does not
  have, and `msoa inspect` shows the SDK each payload was built against.
- **Kernel extensions, System Extensions, DriverKit and virtualisation apps**
  cannot be translated. They need OS-level support.
- **Signing is ad-hoc.** The translated copy is not notarised. macOS accepts it
  locally, but Gatekeeper may ask you to right-click → Open the first time. MSoA
  clears the quarantine attribute by default.
- **App Store apps** are licensed to the Apple ID that bought them; translate
  only software you are allowed to run.
- **`--target` above your macOS** is allowed but pointless for local use — the
  result will not launch on your Mac; it is only useful to prepare a bundle for
  another machine.
- **`.pkg` installers** are only expanded to extract the `.app` payload; MSoA
  does not run installer scripts.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `otool: command not found` | `xcode-select --install` (Command Line Tools) |
| App opens then quits immediately | `msoa inspect` the app: a missing system framework or API is the usual cause |
| `missing dependencies` warning | Add the libraries to `~/.msoa/frameworks` and retranslate with `--force` |
| "app is damaged" from Gatekeeper | `xattr -dr com.apple.quarantine /path/to/App.app`, or right-click → Open |
| Nothing happens on `open` | Check `msoa history`, read the newest report; try launching from Terminal to see stderr |
| hdiutil cannot mount the image | Open the `.dmg` in Finder once, or drag the app out and pass the `.app` instead |
| An update or `sysupdate` says it could not download | `msoa online`: it shows which endpoint failed, whether a mirror answered, and whether GitHub is rate limiting you (`MSOA_GITHUB_TOKEN` lifts that) |

The Windows symptoms — `running scripts is disabled on this system`,
`Add-AppxPackage failed`, an app still saying it needs a newer Windows, a layer
that does not apply, a manifest that does not fit — are in the
[Windows troubleshooting table](win/README.md#troubleshooting).

## Machine-readable output

Two commands produce JSON that is stable enough to parse in a script or a bug
report, and both are described by JSON Schemas shipped in the repository under
[`data/schemas/`](data/schemas/):

- `msoa compat <app> --json` prints the compatibility plan (schema 1). Schema:
  [`data/schemas/msoa-compat.schema.json`](data/schemas/msoa-compat.schema.json).
- `msoa shim` (and `msoa translate --shim`) write `Contents/.msoa-shim.json`
  (schema 1) with every stubbed library, the exported symbols and whether the
  result was verified. Schema:
  [`data/schemas/msoa-shim.schema.json`](data/schemas/msoa-shim.schema.json).

Both documents carry a `schema` field (always `1` for these formats) and a
`generator` field with the MSoA version, so a consumer can tell which format it
is looking at before parsing the rest. The schemas are written against JSON
Schema draft 2020-12 and can be used to validate output with any standard
validator, for example:

```sh
python3 -m jsonschema -i /path/to/.msoa-shim.json data/schemas/msoa-shim.schema.json
```

## Development

The test suite stubs the macOS tools (`hdiutil`, `otool`, `codesign`,
`PlistBuddy`…) so the whole pipeline can be exercised anywhere:

```sh
./tests/smoke.sh
```

Two focused suites check the promises the README makes. The compatibility lint
keeps every script inside what the oldest supported macOS provides (bash 3.2
and the BSD userland), and the convert matrix walks every ordered pair of
containers and proves the payload survives the trip:

```sh
./tests/compat-lint.sh
./tests/convert-matrix.sh
./tests/ai.sh
```

`tests/ai.sh` covers MSoA-0.5B: activation from a sentence, the plan chosen for a
compressible tree and for incompressible bytes, archive integrity after packing,
`--json`, `--force`, `--strip-junk`, the offline behaviour of the web layer, the
result parser against a saved fixture, that the shipped model has only finite
weights and actually separates the plans, that the awk runtime and the Python
trainer agree value by value, and that a short retrain still learns.

The Windows port has its own suite, which runs on Windows, Linux and macOS:

```powershell
pwsh -NoProfile -File win\tests\smoke.ps1
```

The suite stubs the host tools, so it runs anywhere; the parts that need a real
OS are covered by GitHub Actions on every push to `main`:

- `.github/workflows/e2e-macos.yml` runs the full suite on `macos-15` and
  `macos-15-intel` (Intel and Apple Silicon), including `plutil` + `open`
  validation of the native `.app` bundle produced by `msoa convert ... -e app`.
- `.github/workflows/e2e-windows.yml` runs on `windows-2022` and
  `windows-latest` with both PowerShell 7 and Windows PowerShell 5.1, exercising
  real PE/MSIX patching, registry layers and the network.

Layout:

```
bin/msoa              entry point
lib/msoa/00-common.sh logging, version math, paths
lib/msoa/05-net.sh    the one network layer: retries, token, mirror, cache, offline
lib/msoa/10-detect.sh host detection
lib/msoa/15-hardware.sh cores, memory, GPU, disk space, worker count
lib/msoa/20-bundle.sh Info.plist and Mach-O helpers
lib/msoa/30-dmg.sh    dmg/zip/pkg staging
lib/msoa/40-inspect.sh analysis, scan, inspect
lib/msoa/50-translate.sh the pipeline, install, run, revert
lib/msoa/52-compat.sh the plan behind the verdict (compat, --json)
lib/msoa/55-shim.sh   stub dylibs for system libraries this macOS lacks
lib/msoa/60-report.sh report files and history
lib/msoa/65-convert.sh transport wrappers between containers (convert)
lib/msoa/convert-iso.pl minimal ISO9660 writer/reader for convert
lib/msoa/70-update.sh update, update-all, sysupdate, app registry
lib/msoa/80-online.sh online: which endpoint answers, and what it costs
lib/msoa/85-ai.sh     MSoA-0.5B: profile, plan, verify, research (optimize)
lib/msoa/ai/          the student network: features, dataset, trainer, awk scorer
lib/msoa/90-cli.sh    commands and dispatch
lib/msoa/macho-minos.pl the Mach-O minos patcher
data/AppIcon.icns     icon shipped inside every native .app wrapper (convert)
data/frameworks.tsv   advisory framework → macOS table
data/win-builds.tsv   Windows build → release name table (Windows port)
data/ai/msoa-0.5b.json the model card: teacher architecture, objectives, limits
data/ai/student.tsv   785-parameter distilled planner (generated, committed)
data/ai/optimize.jsonl measured plan outcomes the student was trained on
data/ai/recipes.tsv   offline optimisation knowledge, printed with the plan
tests/                stubs, smoke test, compatibility lint, convert matrix
install.ps1           the Windows installer
win/bin/msoa.ps1      Windows entry point (bin/msoa.cmd is the shim)
win/lib/              the Windows port, one file per concern
win/tests/            its suite and the PE/MSIX fixtures it builds
win/README.md         the Windows port in full
```

Everything is Bash 3.2 compatible on purpose: that is the `/bin/bash` shipped
with macOS, so no Homebrew, Python or Node runtime is required.

## Uninstall

```sh
msoa uninstall          # keeps your reports
msoa uninstall --purge  # removes reports too
```

On Windows:

```powershell
msoa uninstall          # keeps your reports
msoa uninstall --purge  # removes reports too
```

There is no separate PowerShell uninstall script: `msoa uninstall` is the way,
and it refuses to run inside a source checkout. It removes the installed scripts
and the `msoa.cmd` shim, and it leaves compatibility layers alone on purpose —
`msoa unlayer --all` removes those, because they belong to the apps you keep.

Or without the CLI:

```sh
curl -fsSL https://raw.githubusercontent.com/ciao22king/MSoA/main/uninstall.sh | bash
```

## Roadmap

Planned work, ordered by importance. Items already shipped are marked done;
the rest are open. PRs welcome — see the [Development](#development) section.

### P0 — blocking / high impact

- [ ] **Real API shim generation.** Today `msoa shim` builds a stand-in that
  returns NULL for every symbol. Generate per-symbol stubs from the binary's
  undefined references so a feature degrades gracefully instead of aborting.
- [x] **Cross-OS convert round-trip test in CI.**
  [`tests/convert-matrix.sh`](tests/convert-matrix.sh) converts one payload to
  every container (zip/iso/dmg/exe/app) and back, for every ordered pair, and
  diffs the recovered tree; it runs in CI on the Linux smoke job and on the
  macOS runners, where the real `ditto` is used instead of the stub.
- [ ] **Windows XP end-to-end on a real XP VM.** The suite stubs the host
  tools; a real-OS run on XP SP3 would close the last gap (TLS 1.2 is
  unavailable there, so the local/checkout path is the only one).
- [x] **Document the `.msoa-shim.json` schema** — published as
  [`data/schemas/msoa-shim.schema.json`](data/schemas/msoa-shim.schema.json)
  (JSON Schema draft 2020-12), alongside the `compat --json` schema at
  [`data/schemas/msoa-compat.schema.json`](data/schemas/msoa-compat.schema.json).
  The shim's ABI contract (stub return values, rpath layout, manifest fields)
  is described in [`lib/msoa/55-shim.sh`](lib/msoa/55-shim.sh).

### P1 — important, not blocking

- [ ] **Signed, notarized release bundles.** Publish tagged releases with
  checksums and a Sparkle feed entry so `msoa self-update` and `msoa update`
  have a stable source of truth.
- [ ] **Framework pack coverage.** Extend `data/frameworks.tsv` and add a
  `msoa sysupdate` flow that pulls the newest compatible pack automatically.
- [ ] **`.pkg` installer translation.** Translate component packages, not just
  flat ones, and preserve pre/post-install scripts with adjusted paths.
- [x] **macOS 10.13–10.14 hardening.**
  [`tests/compat-lint.sh`](tests/compat-lint.sh) now fails the build on bash 4
  features and GNU-only flags, so the claim cannot rot silently. The audit found
  one `stat -c` fallback in `lib/msoa/05-net.sh`, replaced with a `perl` `stat`
  that behaves the same on every macOS; `readlink` is called without `-f`.
- [ ] **Windows 7/8.1 real-OS CI.** Add runners (or VMs) covering the older
  Windows builds the port claims to support.
- [x] **`msoa doctor` self-check.** One command that verifies every tool MSoA
  depends on (ditto, codesign, hdiutil, otool/lipo/install_name_tool, clang,
  nm, pkgutil, PlistBuddy, the framework packs and the network layer) and prints
  an actionable install hint for each one that is missing.

### P2 — nice to have

- [ ] **GUI wrapper.** A small native front-end that drives `msoa` for users
  who do not want a terminal.
- [ ] **Localization.** Translate user-facing messages (at least Italian and
  Japanese, given the project's origin).
- [ ] **Plugin system.** Allow third-party translation steps registered via a
  config file, without editing MSoA's own scripts.
- [ ] **Telemetry opt-in.** Anonymous, opt-in usage counts to prioritise which
  gates and frameworks to target next.
- [ ] **Homebrew / winget formulae.** So `brew install msoa` and
  `winget install msoa` work once releases are published.

### Done

- [x] Lower both version gates (Info.plist + Mach-O minos) on macOS.
- [x] Rebind third-party libraries and re-sign bundles.
- [x] Stub dylibs with `--trace` and `--emit-source`.
- [x] Network layer with retries, mirror, cache, offline and token.
- [x] `msoa convert` between zip/iso/dmg/exe/app with a native `.app` wrapper.
- [x] Hardware-aware tuning (cores, thinning, LZFSE, disk space, Rosetta 2).
- [x] Windows port from XP SP3 to 11 with layers and MSIX/PE gates.
- [x] CI on real macOS and Windows runners, including plutil + open.
- [x] Self-update and `msoa update` / `update-all` / `sysupdate`.
- [x] JSON Schemas for `compat --json` and `.msoa-shim.json` (draft 2020-12).
- [x] MSoA-0.5B: an optimiser that reads the request, profiles the payload,
  ranks every container plan with a distilled 785-parameter network, verifies the
  archive, and researches new payload kinds on the web with `curl`.

## License

Apache 2.0. See [LICENSE](LICENSE).
