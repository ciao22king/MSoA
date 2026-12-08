<div align="center">

  <a href="#"><img alt="Apache License 2.0" src="https://img.shields.io/badge/Apache%20License%202.0-FFFFFF?logo=apache&logoColor=D22128"></a>
  <a href="#"><img alt="macOS" src="https://img.shields.io/badge/macOS-000000?logo=apple&logoColor=F0F0F0"></a>
  <a href="#"><img alt="macOS 10.13+" src="https://img.shields.io/badge/macOS-10.13%2B-4B4B4B?logo=apple&logoColor=white"></a>
  <a href="README-Windows.md"><img alt="Windows XP+" src="https://img.shields.io/badge/Windows-XP%2B-0078D4?logo=windows&logoColor=F1F1F1"></a>
  <a href="#"><img alt="Bash 3.2" src="https://img.shields.io/badge/bash-3.2-4EAA25?logo=gnubash&logoColor=white"></a>
  <a href="README-Windows.md"><img alt="PowerShell 2.0+" src="https://img.shields.io/badge/PowerShell-2.0%2B-5391FE?logo=powershell&logoColor=white"></a>
  <a href="#"><img alt="No dependencies" src="https://img.shields.io/badge/dependencies-none-brightgreen"></a>
  <a href="#"><img alt="No root" src="https://img.shields.io/badge/root-not%20required-success"></a>
  <a href="#"><img alt="CLI" src="https://img.shields.io/badge/interface-command%20line-blue"></a>
  <a href="#"><img alt="No VM" src="https://img.shields.io/badge/virtual%20machine-not%20required-lightgrey"></a>
  <a href="#"><img alt="PRs welcome" src="https://img.shields.io/badge/PRs-welcome-brightgreen?logo=github&logoColor=white"></a>


> [!IMPORTANT]
> the project is in beta so please do not complain that something does not work. please open an issue and we’ll fix it. anyone Who wanna contribute that can but do not include code from others


<h1>MSoA — More Support of Apps</h1>

<p><b>Run an app built for a newer macOS — or a newer Windows — on the system you actually have.</b></p>

<p>
  <a href="README-macOS.md#install">Install on macOS</a> ·
  <a href="README-macOS.md">macOS guide</a> ·
  <a href="README-Windows.md">Windows guide</a> ·
  <a href="#quick-start">Quick start</a> ·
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
Windows commands are in [README-Windows.md](README-Windows.md).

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
  stand-in that returns NULL, so the app launches and the one feature that needs
  it degrades instead of failing to start: a dylib on macOS (--trace logs every
  call, --emit-source keeps the generated C) and a stub DLL written byte by byte
  on Windows, with no compiler needed. Both record what they stubbed in
  .msoa-shim.json.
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
  the shell the machine already has, lowering MSIX and PE gates, using the
  compatibility layer Windows ships for runtime version checks, and writing
  stub DLLs for imports this PC does not have.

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
[README-Windows.md](README-Windows.md).

---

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
version while it runs — see [README-Windows.md](README-Windows.md).

## Download the desktop app

The desktop app and the CLI both live on the releases page,
[github.com/ciao22king/MSoA/releases/latest](https://github.com/ciao22king/MSoA/releases/latest).
Each version keeps its own files there, so a download does not expire the way a
CI artifact does, and the page needs no GitHub sign-in.

Four files, each named for the machine it runs on:

- **Windows**: `MSoA-0.1.2-windows-x64-setup.exe`, an NSIS installer for the
  current user (no administrator).
- **Mac with an Intel processor**: `MSoA-0.1.2-macos-x64.dmg`.
- **Mac with Apple Silicon (M1 or later)**: `MSoA-0.1.2-macos-arm64.dmg`.
  To see which Mac you have: Apple menu → About This Mac → *Chip* (Apple M…) or
  *Processor* (Intel). The arm64 image is the one for an Apple Silicon Mac and
  the x64 one only for an Intel Mac; neither runs on the other.
- **The CLI on its own**: `msoa-0.1.2.zip`, the same tree `setup.sh` installs by
  hand, for a machine with neither Homebrew nor Scoop.

On macOS the app is not signed with an Apple certificate, so Gatekeeper blocks
the first launch: open the app with the right mouse button → **Open** → **Open**
again, or go to System Settings → Privacy & Security and choose **Open Anyway**.
Leave Gatekeeper on.

On Windows, SmartScreen shows a blue panel the first time: **More info** →
**Run anyway**.

The desktop app does not ship the CLI: install `msoa` first (Homebrew, Scoop or
the zip above), and it is found automatically; if it is somewhere else, the path
is set in Settings.

## Documentation

| Document | What is in it |
| --- | --- |
| This README | what MSoA is, why it exists, how it works, and what it cannot do |
| [README-macOS.md](README-macOS.md) | how to install and run MSoA on a Mac: every command, option, framework lookup and shim |
| [README-Windows.md](README-Windows.md) | the same for Windows, XP SP3 through 11: MSIX and PE gates, compatibility layers, layers store |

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
[README-Windows.md](README-Windows.md).

## Limits — read this before opening an issue

MSoA is honest about what translation can and cannot do. These are the macOS
limits; the Windows ones are different — a newer Windows cannot be simulated, an
arm64 binary still needs an arm64 PC, and a patched `.exe` stops being signed —
and are under [Limits in README-Windows.md](README-Windows.md#limits).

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
README-macOS.md       the macOS guide: install, commands, options
README-Windows.md     the Windows guide: install, commands, layers
```

Everything is Bash 3.2 compatible on purpose: that is the `/bin/bash` shipped
with macOS, so no Homebrew, Python or Node runtime is required.

## Roadmap

Planned work, ordered by importance. Items already shipped are marked done;
the rest are open. PRs welcome — see the [Development](#development) section.

### P0 — blocking / high impact

- [x] **Real API shim generation.** `msoa shim` no longer stubs every symbol
  blindly: it rebuilds the APIs that can be rebuilt from public documentation,
  with a central registry
  ([`lib/msoa/shim/registry.tsv`](lib/msoa/shim/registry.tsv)) and typed data
  symbols. Shipped: the UniformTypeIdentifiers C API (10 functions, 57 `UTType*`
  constants), for the 2 apps that trip over it; ScreenCaptureKit's
  `SCShareableContent` (1 class, 3 documented queries answering with an empty
  content set); and UserNotifications' request surface (6 classes, 2 constants,
  12 methods, refusing permission and delivery the way the API documents a
  refusal), so an app that asks at launch degrades instead of dying on an
  unrecognized selector. The rest of the catalogue is ranked from real undefined
  symbols in 11 open-source apps, measured by
  [`tools/shim-corpus.py`](tools/shim-corpus.py) and carded in
  [`docs/shim-api-priority.md`](docs/shim-api-priority.md) — the tables there
  are that tool's output, and [`tests/corpus.sh`](tests/corpus.sh) fails when the
  document and the data disagree. Swift-only frameworks (SwiftUI, Combine,
  AppIntents, SwiftData, CryptoKit, Translation) stay NULL stubs because their
  symbols are Swift ABI, not C; `Network.framework` stays a stub because the
  measured corpus has no `nw_*` references to rank it. Tests:
  [`tests/shim-api.sh`](tests/shim-api.sh) and the shim block in
  [`tests/smoke.sh`](tests/smoke.sh).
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

- [ ] **Signed, notarized release bundles.** No tag and no release exists yet,
  so `msoa self-update` correctly reports "no release tag installed" and the
  installers download the source archive of a branch. A tagged release (with a
  Sparkle feed entry) is what makes `self-update`, the Homebrew formula and the
  winget manifests real.
- [ ] **Framework pack coverage.** Extend `data/frameworks.tsv` and add a
  `msoa sysupdate` flow that pulls the newest compatible pack automatically.
- [x] **`.pkg` installer translation.** Component packages translate too:
  `pkgutil --expand-full` yields the payloads, and the app is located inside.
  A package's `preinstall`/`postinstall` scripts are not run and not rewritten —
  the translated app installs where the package said, so their paths still name
  the right place — and they are copied beside the output as
  `<name>-pkg-scripts/` so translation cannot lose them.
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
- [x] **Localization.** Italian and Japanese catalogues
  ([`data/i18n/`](data/i18n)) translate the messages whose text does not change
  shape; a line without a translation stays English, by design. `MSOA_LANG=it`
  or `ja`, or the system locale, picks one up. Regenerated with
  [`tools/i18n-build.sh`](tools/i18n-build.sh).
- [x] **Plugin system.** Third-party translation steps registered in
  `~/.msoa/plugins.tsv` (`name<TAB>stage<TAB>command`), run at `post-translate`
  before MSoA signs the bundle, with a timeout and a failure that never aborts
  the translation. `msoa plugins` lists them, `msoa plugins check` validates the
  file.
- [ ] **Telemetry opt-in.** Anonymous, opt-in usage counts to prioritise which
  gates and frameworks to target next.
- [x] **Package managers.** MSoA installs from the Homebrew tap
  (`brew install ciao22king/msoa/msoa`, v0.1.2), from the Scoop bucket
  (`scoop bucket add msoa https://github.com/ciao22king/scoop-msoa`, then
  `scoop install msoa`) and through a winget PR to `microsoft/winget-pkgs`
  (#499218) waiting for a moderator. A Chocolatey package sits in
  [`packaging/chocolatey`](packaging/chocolatey). What each channel needs at a
  release is written down in [`packaging/SETUP.md`](packaging/SETUP.md).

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
