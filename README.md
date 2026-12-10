STILL IN BETA WHOEVER WANNA CONTRIBUTE OR TEST IT CAN 

# MSoA — More Support of Apps

MSoA runs an app that asks for a newer macOS or a newer Windows on the machine
you have. It changes the app, not the operating system: no root, no SIP change,
and every change can be undone.

[![macOS end-to-end](https://img.shields.io/github/actions/workflow/status/ciao22king/MSoA/e2e-macos.yml?branch=main&label=macOS%20e2e)](https://github.com/ciao22king/MSoA/actions/workflows/e2e-macos.yml)
[![Windows end-to-end](https://img.shields.io/github/actions/workflow/status/ciao22king/MSoA/e2e-windows.yml?branch=main&label=Windows%20e2e)](https://github.com/ciao22king/MSoA/actions/workflows/e2e-windows.yml)
[![Desktop app](https://img.shields.io/github/actions/workflow/status/ciao22king/MSoA/gui.yml?branch=main&label=desktop%20app)](https://github.com/ciao22king/MSoA/actions/workflows/gui.yml)

## Why MSoA exists

An app refuses to start and says:

- `requires macOS 14.0 or later`
- `This app requires Windows 11`
- `You can't use this version of the application with this version of macOS`

The usual answers are a newer OS, a patched installer, a virtual machine or a
second computer. Each one changes the system you depend on. MSoA changes only
the app: it lowers the version gate, supplies the libraries the app expects, and
signs the result again. Your OS, its updates and your other apps stay as they
are.

## How it works, in short

- **A gate for each app.** On macOS the gate is `LSMinimumSystemVersion` in
  `Info.plist` and the Mach-O deployment target (`minos`). On Windows it is an
  MSIX `MinVersion` or the version fields in a PE header. MSoA reads the real
  requirement and lowers it to your system.
- **Plugins.** A translation can run your own steps at `post-translate`, before
  MSoA signs the bundle. They are listed in `~/.msoa/plugins.tsv`.
- **API shims.** When a library is missing, MSoA can build a stand-in that
  returns `NULL`, so the app starts and the one feature that needs the library
  degrades. On macOS it writes a dylib; on Windows it writes a stub DLL. Both
  record what they replaced in `.msoa-shim.json`.
- **Reversible.** `msoa revert` restores the original gates. `msoa revert-shim`
  restores the original library links. The input file is never modified unless
  you ask for it with `--replace`.

MSoA cannot add an API that your OS never had. When that is the problem,
`msoa scan` and `msoa inspect` name the missing framework or symbol instead of
giving you an app that crashes later.

## Install

### Homebrew (macOS)

```sh
brew install ciao22king/msoa/msoa
```

### Scoop (Windows)

```powershell
scoop bucket add msoa https://github.com/ciao22king/scoop-msoa
scoop install msoa
```

### Release assets

Release [v0.1.6](https://github.com/ciao22king/MSoA/releases/tag/v0.1.6) has four
files:

| File | For |
| --- | --- |
| `MSoA-0.1.6-windows-x64-setup.exe` | Windows x64, NSIS installer for the current user |
| `MSoA-0.1.6-macos-x64.dmg` | Intel Mac |
| `MSoA-0.1.6-macos-arm64.dmg` | Apple Silicon Mac |
| `msoa-0.1.6.zip` | the command line tool alone, for a machine with no package manager |

The installers are not signed with a vendor certificate. On macOS, open the app
with the right mouse button, choose **Open**, then **Open** again. On Windows,
choose **More info**, then **Run anyway**.

### From source

macOS and Linux:

```sh
git clone https://github.com/ciao22king/MSoA.git
cd MSoA
./setup.sh --prefix "$HOME/.local"
```

Windows:

```powershell
powershell -ExecutionPolicy Bypass -File .\setup.ps1
```

`setup.bat` does the same from a double-click. `setup.sh` and `setup.ps1` put the
tree under `<prefix>/share/msoa` and link `<prefix>/bin/msoa`. They never ask
for sudo or administrator rights. `install.sh` and `install.ps1` are the lower
level installers that the setup scripts call.

## Use

```sh
# What does this app need, and can it run here?
msoa scan ~/Downloads/SomeApp.dmg

# Full report: versions, architectures, dependencies
msoa inspect ~/Downloads/SomeApp.dmg

# What it would take to run here, and the command to do it
msoa compat ~/Downloads/SomeApp.dmg

# Bundled frameworks found inside an app
msoa frameworks ~/Downloads/SomeApp.app

# Browse the catalogue of hard-to-translate apps
msoa apps
msoa apps --query chrome
msoa apps --json

# Make a copy that launches on this machine
msoa translate ~/Downloads/SomeApp.dmg

# Translate, fetch missing frameworks, install, and drop the installer
msoa install ~/Downloads/SomeApp.dmg

# Translate, optimise, then launch
msoa run ~/Downloads/SomeApp.dmg

# Undo a translation
msoa revert ~/Applications/MSoA/SomeApp.app
```

`msoa apps` lists the apps in `data/translate-profiles.tsv`. Each line gives the bundle id, the name, the class, the blockers and the strategy. `--query` keeps the apps whose name or bundle id contains the text. `--json` prints an array with `bundleId`, `name`, `class`, `blockers`, `strategy` and `note`.

`translate` writes to `~/Applications/MSoA` by default. Use `--output DIR` to
choose another folder.

Apps and packs keep themselves current:

```sh
msoa update <app|name>   # update one app to its newest usable version
msoa update-all          # update every app MSoA has translated
msoa sysupdate           # refresh the compatibility table
msoa self-update         # install the latest release of MSoA itself
```

`msoa help` lists every command. `msoa doctor` checks the tools MSoA needs.

On Windows the same flow is `msoa scan`, `msoa compat`, `msoa install` and
`msoa run`. See [README-Windows.md](README-Windows.md).

## Desktop app

`gui/` holds the desktop app: Tauri 2, React 19, TypeScript and Vite. It is a
window over the `msoa` command line. Each screen runs the CLI and shows what
came back. The Catalogue screen lists the apps in the catalogue. Search by name, bundle id, class or blocker, filter by class, and pick an app to read its blockers, strategy and note. The app does not include the CLI, so install `msoa` first; if it is
in a different place, set the path in Settings.

You need Node 20 or newer, the Rust toolchain and the Tauri system dependencies
for your platform.

```sh
cd gui
npm ci
npm run tauri dev      # the app, with the Tauri bridge
```

`npm run dev` starts only the Vite server in a browser. Every screen works, but
there is no bridge, so the app cannot run the CLI.

Build the app and its installer:

```sh
cd gui
npm ci
npm run build          # tsc --noEmit && vite build
npx tauri build        # the app and its installer
```

The installers land in `gui/src-tauri/target/release/bundle/`: an NSIS `.exe`
on Windows and a `.dmg` on macOS. The `MSoA desktop app` workflow
(`.github/workflows/gui.yml`) builds all three installers on a push that touches
`gui/**`, and attaches them to a release on a `v*` tag.

Other scripts in `gui/package.json`: `npm run typecheck` runs `tsc --noEmit`,
`npm run icons` rebuilds the app icons, and `node scripts/contrast.mjs` checks
the colour contrast of both themes.

## Windows port

`win/` is the PowerShell port of the same idea. It runs on Windows XP SP3 and
later, with Windows PowerShell 2.0 or newer, and uses PowerShell 7 when it is
installed.

- `win/bin/msoa.ps1` is the entry point; `win/bin/msoa.cmd` is the shim on
  `PATH`.
- `win/lib/` holds the port, one file per concern, numbered `00` to `90`:
  `00-common`, `05-compat`, `10-host`, `20-pe`, `30-manifest`, `40-analyze`,
  `50-translate`, `55-shim`, `60-layer`, `65-convert`, `70-net`, `71-update`,
  `75-fetch`, `76-libraries`, `79-sysupdate`, `85-ai`, `86-bench`,
  `88-plugins`, `90-cli`.
- `win/launcher/msoa.c` is the small launcher that the release zip carries as
  `msoa.exe`.
- `data/schemas/msoa-compat-windows.schema.json` is the contract for
  `msoa compat --json` on Windows.

Run the test suite on Windows, Linux or macOS:

```powershell
pwsh -NoProfile -File win\tests\smoke.ps1
```

The suite stubs the host tools, so it runs anywhere. `win/tests/schema-validator.ps1`
is the small JSON Schema validator the suite uses to check the document that
`msoa compat --json` prints against `data/schemas/msoa-compat-windows.schema.json`.
`win/tests/fixtures.ps1` builds the PE and MSIX fixtures.

The full guide, including the compatibility layers and the limits, is in
[README-Windows.md](README-Windows.md).

## Project status

Version **0.1.6**, released 2026-12-10. The project is in beta.

**Stable enough to use:**

- `msoa scan`, `inspect`, `compat`, `translate`, `install`, `run` and `revert`
  on macOS.
- The Windows port: `scan`, `compat`, `translate`, `install`, `run`, `layer`,
  `unlayer` and `revert`.
- `msoa convert` between zip, iso, dmg, exe and app.
- `msoa update`, `update-all`, `sysupdate` and `self-update`.
- The plugin system and the Italian and Japanese catalogues in `data/i18n/`
  (`MSOA_LANG=it` or `ja`).
- The desktop app, with its ten screens.

**Experimental:**

- The API shims. Only a few frameworks are rebuilt from public documentation
  (UniformTypeIdentifiers, part of ScreenCaptureKit, part of UserNotifications);
  the rest are `NULL` stubs. See `docs/shim-api-priority.md`.
- MSoA-0.5B, the small optimiser that ranks container plans (`msoa ai`).
- The SwiftUI2 demo in `swiftui2/`, which tests whether an app can carry the
  Swift runtime on macOS 10.13.
- Windows XP SP3 and Windows 7/8.1. The suite stubs the host tools, and CI runs
  on Windows 10 and 11 only.

**Tests and CI.** The tests are shell scripts in `tests/` and PowerShell scripts
in `win/tests/`. There is no pytest suite. Run them with:

```sh
./tests/smoke.sh
./tests/shim-api.sh
./tests/corpus.sh
./tests/compat-lint.sh
./tests/convert-matrix.sh
./tests/ai.sh
```

The workflows in `.github/workflows/` are:

| Workflow | What it does |
| --- | --- |
| `e2e-macos.yml` | unit smoke tests on Linux, then the full macOS flow on `macos-15` and `macos-15-intel` |
| `e2e-windows.yml` | the Windows suite on Linux with PowerShell 7, then on `windows-2022` and `windows-latest` with PowerShell 7 and Windows PowerShell 5.1 |
| `gui.yml` | builds the three desktop installers |
| `msoa-bot.yml` | checks and merges pull requests |
| `windows-package.yml` | builds `msoa-<version>.zip` and attaches it to a tag's release |
| `swiftui2.yml` | builds and checks the SwiftUI2 demo |

**Known limits:**

- MSoA cannot add an API your OS never had. The app may still crash.
- Kernel extensions, System Extensions, DriverKit and virtualisation apps cannot
  be translated.
- Signing is ad hoc, not notarised. Gatekeeper and SmartScreen ask once. An
  app with the hardened runtime and library validation can still refuse to
  launch after a translation: an ad-hoc signature has no team to validate
  against. `msoa scan` says so before you translate.
- An arm64-only app cannot run on an Intel Mac, and the reverse needs Rosetta 2.
- `.pkg` installers are only expanded to extract the `.app` payload. MSoA does
  not run installer scripts.
- The winget manifest is in a pull request to `microsoft/winget-pkgs` and waits
  for a moderator. The Chocolatey package is in `packaging/chocolatey` and needs
  an API key to push. The MacPorts `Portfile` is in `packaging/macports` and is
  not submitted yet. Homebrew and Scoop are live.

## Repository layout

```
bin/msoa              entry point for the command line tool
lib/msoa/             the macOS implementation, one file per concern (00-90)
lib/msoa/ai/          the optimiser: features, dataset, trainer, review.py
lib/msoa/shim/        the shim sources and the framework registry
gui/                  the desktop app: Tauri 2, React 19, TypeScript, Vite
win/                  the Windows port: bin, lib (00-90), launcher, tests
packaging/            homebrew, scoop, winget, chocolatey, macports manifests
data/                 schemas, i18n catalogues, framework and build tables
tests/                shell test suites and their stubs
tools/                helper scripts, including the i18n build
docs/                 shim priority notes and the SwiftUI2 workflow notes
swiftui2/             a small SwiftUI 2 demo for macOS 10.13
.github/workflows/    CI workflows
```

## Contributing and MSoA-Bot

Pull requests go to `main`. MSoA-Bot (`.github/workflows/msoa-bot.yml` and
`.github/msoa-bot/run.sh`) checks every pull request and comments a table with
the result. It checks size, description, paths, workflow changes, binaries,
secrets, syntax, shellcheck and an AI risk score from
`lib/msoa/ai/review.py`.

The bot merges a pull request when every check passes and the author is
`ciao22king`, or the author has a known or trusted level. Otherwise it adds the
label `msoa-bot:rejected` and a comment with the failed checks. A rejected pull
request is never closed. A maintainer can add the label `msoa-bot:trusted` to
force the trusted level for one pull request.

Pull requests from forks are skipped, because a fork gets a read-only token. A
maintainer reviews them by hand.

## Links

- Site: [msoa.podu.dev](https://msoa.podu.dev) — [run new apps](https://msoa.podu.dev/run-new-apps), [install](https://msoa.podu.dev/install), [commands](https://msoa.podu.dev/commands), [Windows](https://msoa.podu.dev/windows), [FAQ](https://msoa.podu.dev/faq), [changelog](https://msoa.podu.dev/changelog), [support](https://msoa.podu.dev/support)
- Releases: [github.com/ciao22king/MSoA/releases](https://github.com/ciao22king/MSoA/releases)
- Changelog: [CHANGELOG.md](CHANGELOG.md)
- macOS guide: [README-macOS.md](README-macOS.md)
- Windows guide: [README-Windows.md](README-Windows.md)
- License: Apache 2.0, see [LICENSE](LICENSE)
