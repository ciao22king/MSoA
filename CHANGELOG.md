# Changelog

All notable changes to MSoA are written here. The format is
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project follows
[semantic versioning](https://semver.org/spec/v2.0.0.html): the Windows zip, the
macOS source archive and the two desktop installers of one release share the
same tag.

## [Unreleased]

### Added

### Changed

### Fixed

## [0.1.6] — 2026-12-10

### Added

- **A bundled-frameworks detector** (`b4ff7b5`): `msoa_detect_frameworks` recognises
  15 frameworks shipped inside an app (CEF, Qt, GTK, Java, .NET/Mono, Unity,
  Unreal, Rosetta, Electron, Tauri, Flutter, embedded Python, Adobe CEP, MoltenVK,
  embedded WebKit) and the catalogue carries them as blockers.
- **`msoa frameworks <app> [--json]`** (`9496324`): prints the bundled frameworks
  found inside an app, as text or as a JSON object with `app`, `bundleId`,
  `profile`, `blockers` and `frameworks`.
- **`frameworks` in `msoa compat` and in the report** (`9bf41ab`): the JSON of
  `msoa compat --json` and of `msoa-translation.json` now carry a `frameworks`
  array, and the GUI Scan screen shows the frameworks as small labels.
- **61 more apps in the catalogue** (`a81b533`): `data/translate-profiles.tsv`
  grows from 62 to 123 apps.
- **`msoa apps [--json] [--query <text>]`** (`7029f71`): lists the catalogue of
  hard-to-translate apps, as five tab-separated columns or as a JSON array.
  The JSON carries `note` too (`580ce0c`).
- **A Catalogue screen in the desktop app** (`575fb51`, `d576f4f`): lists the
  apps the command returns, with a text search, a filter per class and the
  blockers, strategy and note of the selected app.

### Changed

- **`msoa compat` and the Scan screen show the frameworks** (`9bf41ab`): the text
  output, the JSON and the Scan screen now list the frameworks found inside the
  app.

### Fixed

- **Temporary folders not cleaned up** (`3e26a59`): `msoa_tmpdir` now registers its
  path in a shared file so the cleanup trap sees it.
- **The wrong app picked from a dmg** (`3e26a59`): `msoa_find_app_dir` sorts by
  path depth instead of string length.
- **Invalid JSON with control characters** (`3e26a59`): `msoa_json_escape` now
  escapes `\n`, `\r`, `\t` and drops C0 control bytes.
- **The plist backup lost** (`57cb7df`): the backup guard now keeps the original
  plist.
- **Windows setup exit code** (`57cb7df`): `setup.ps1` redirects to `$null`
  instead of `Out-Null`.
- **Catalogue parsing** (`1e571a1`): blank and comment lines are skipped, empty
  fields stay aligned, and the field separator is `|`.
- **`null` counts in the report** (`1e571a1`): empty counts are no longer printed
  as `null`.
- **The GUI stayed silent on errors** (`1e571a1`): `readCompat` returns the error
  instead of `null`.
- **CLI options without a value** (`8ffa967`): `msoa_parse_translate_opts` handles
  `--`, empty values and several positional arguments.
- **Revert counted a restore that never happened** (`8ffa967`): `restored` only
  increments when the shim really restores a load command.
- **CI hid errors** (`8ffa967`): the shim dry-run step uses `set -e` and the
  history step no longer has `|| true`.

- **The catalogue header row counted as an app** (`f01467a`): `msoa apps`
  printed the first line of `translate-profiles.tsv` as an app and counted 153
  instead of 152.

## [0.1.5] — 2026-12-09

This release makes MSoA translate much more than an Info.plist.

### Added

- **A catalogue of hard-to-translate apps** (`0535d27`): `data/translate-profiles.tsv`
  lists 62 widely used apps with their class, their blockers (hardened runtime,
  library validation, nested XPC services, Swift runtime, arm64-only binaries,
  kernel extensions, the VM framework, Metal) and the strategy for each one.
- **The runtime exceptions a re-sign needs** (`0142357`): signing adds
  `disable-library-validation`, `allow-dyld-environment-variables`, and
  `allow-jit` plus `allow-unsigned-executable-memory` for apps that use a JIT,
  merged into the original entitlements instead of replacing them.
- **A translation report inside the app** (`e615b02`): every translated app carries
  `Contents/Resources/msoa-translation.json` with what was patched, how many
  plists and binaries were lowered, how many payloads were signed, the profile
  and the target.
- **A guide to the hard apps** (`0535d27`): `docs/translate-harder-apps.md` explains
  each blocker and the real limit — MSoA can force the gates and the signature,
  but it cannot invent a missing operating-system API.

### Changed

- **`translate` reads the profile first** (`1935cec`): it looks the app up in the
  catalogue and says what will be forced, and warns when a blocker makes the app
  impossible to run on the target.
- **`msoa compat` and the GUI Scan screen show the profile** (`d50530e`): the JSON,
  the normal text output and the Scan screen carry the class and the blockers.
- **Nested payloads are all signed** (`1935cec`): frameworks, XPC services, plug-ins,
  library folders, `.node` modules and `.dof` files are signed too, even without
  the executable bit.

## [0.1.4] — 2026-12-09

Fixes that make the app and the tests run on every machine the project
supports, and a CI that shows every failure instead of the last lines.

### Fixed

- **The GUI on macOS 10.15**: the app asks for macOS 10.15, weak-links the
  framework that macOS 11 introduced, and says why a launch failed instead
  of staying silent (`faca894`, `832270`).
- **The GUI file dialogs**: a rejected dialog now shows its error on screen
  instead of failing quietly (`cd2f912`).
- **GUI runs cannot hang forever**: a second start is refused while a run
  is active, runs claim their id atomically, and the version probe has a
  deadline and an output cap (`135da18`, `6672dcf`, `ef41c10`, `ed90400`).
- **Options without a value are refused**: `online --timeout`, `translate
  --format`, `bench --keep` and a trailing `ai` option no longer loop or
  run with a made-up value (`d318abc`, `ad5fc13`, `d5caa1b`, `d2bb9cb`).
- **The installer on Windows**: `setup.ps1` no longer reports success when
  an installer failed, and `install.ps1` falls back when `LOCALAPPDATA`
  is unset (`204ade8`, `790e434`).
- **The root `.ps1` lint step in CI**: PSScriptAnalyzer now analyzes one
  file at a time; passing both file paths at once made the cmdlet refuse
  the call before any analysis ran (`670b30c`).

### Changed

- **Tests run on macOS without GNU timeout**: a portable timeout helper
  runs the real checks on macOS, where `timeout` is not installed by
  default, and reports a missing tool as a failure instead of a refusal
  (`3dc275f`).
- **Bench is bash 3.2 safe**: no `case` inside a command substitution, and
  equal plans at equal bytes are reported as a tie, not a failure
  (`fa9e07b`).
- **CI failures are readable**: the test runner prints every FAIL line of
  a red test, the summary carries one block per red test with its
  reproduce command, and the full log is kept as a build artifact
  (`6897e2e`).
- **Intel macOS jobs use `macos-15-intel`**: the `macos-13` image was
  retired, so jobs aimed at it never started; actionlint learns the new
  label from its own configuration file (`289a45b`).
- **Shell lint is clean at warning severity**: the false positives of a
  sourced library are declared once, and the real findings are fixed in
  the code (`ef03371`).

## [0.1.2] — 2026-12-08

The release that puts a window on the command line.

### Added

- **The desktop app**, built with Tauri 2 and React: one native window on macOS
  and Windows, in warm light and warm dark, following the system theme (or set
  by hand), with a reduced-motion setting and a minimum width of 940 px.
- **Ten screens**, each one over a command the CLI already has, with no invented
  data: Home (what the machine and the command are), Scan (`msoa compat --json`,
  with identity, launch gate, verdict, dependencies and the raw JSON), Translate
  (`msoa translate`, with the output and the report path it printed), Run (the
  apps the CLI recorded, launched through the same pipes), Libraries, Plugins
  (`~/.msoa/plugins.tsv`, edited with a form and a raw check), AI
  (`msoa ai --dry-run`, the measured profile and the ranked plans), Updates
  (`update --check`, `update`, `sysupdate`), History (the reports the CLI writes)
  and Settings.
- **A live log** on every screen that runs a command: stdout and stderr as they
  arrive, a Stop button, and the exit code and duration once it ends. A failed
  command is also one plain line on screen, not only in the log.
- **Keyboard throughout**: `Cmd/Ctrl+,` for Settings, `Cmd/Ctrl+Enter` for the
  primary action of the screen, `Esc` to stop a running command, `Esc` to close
  the plugin sheet and the raw JSON, `Enter` or `Space` on a selectable table
  row, and a visible focus ring everywhere.
- **Settings that answer back**: `Test` runs the command at the path in the field
  and shows the version and data folder it reports, or the exact error if it is
  not MSoA; `Open config folder` opens the folder holding `settings.json`.
- **Accessibility**: one `<h1>` per screen, a `<nav>` with the current page
  marked, `aria-hidden` on every decoration, real labels on fields, live regions
  for a run's outcome, `inert` behind the plugin sheet with focus trapped inside
  it and given back on close, and `<html lang>` following the language setting.
- **Measured contrast**: `gui/scripts/contrast.mjs` reads the palette, prints the
  WCAG ratio of all 46 text/background pairs of both themes and exits 1 below
  4.5:1 (3:1 for large text).
- **The sidebar says which version is which**: when the window and the command
  disagree, it shows both (`app 0.1.2 · cli 0.1.1`), because a new window over an
  old command is the case worth knowing about.
- **Release installers** named for the machine they run on:
  `MSoA-0.1.2-windows-x64-setup.exe`, `MSoA-0.1.2-macos-x64.dmg` and
  `MSoA-0.1.2-macos-arm64.dmg`, attached to the tag's release by the `GUI`
  workflow, which refuses a tag that disagrees with the bundle version.

### Changed

- The version the window displays is read from `gui/package.json` at build time,
  so the app has one place to bump instead of two.

### Known limits

- The installers are not signed: macOS Gatekeeper needs **Open** → **Open** (or
  Privacy & Security → **Open Anyway**) on the first launch, and Windows
  SmartScreen needs **More info** → **Run anyway**. The macOS build is signed
  ad hoc, not notarised.
- The desktop app does not include the CLI. It looks for `msoa` on its own, and
  the path can be set in Settings.
- Release artifacts expire after 90 days, so the installers of a version live on
  its release, not in the Actions run.

## [0.1.1] — 2026-12-07

### Added

- Packaging for the channels that install the CLI: a Homebrew tap
  (`brew install ciao22king/msoa/msoa`), a Scoop bucket, winget manifests and a
  Chocolatey package, plus a MacPorts `Portfile` kept in `packaging/`. What each
  channel needs at a release is written down in `packaging/SETUP.md`.
- `msoa update` / `update-all` and `msoa sysupdate`, which read the app's own
  feed and refresh the compatibility table the CLI keeps in its data folder.

### Changed

- The release has two assets: the source archive of the tag for macOS, and the
  portable `msoa-<version>.zip` for Windows.

## [0.1.0] — 2026-12-07

### Added

- First release of MSoA: `msoa scan`, `translate`, `compat`, `install`, `run`,
  `shim`, `revert` and `convert`, lowering the macOS `Info.plist` and Mach-O
  version gates and the Windows NT version gate, rebinding the libraries an old
  system never shipped, and re-signing the bundle ad hoc — with no root, no SIP
  change and no virtual machine.
- The plugin system (`~/.msoa/plugins.tsv`, run at `post-translate`), the Italian
  and Japanese catalogues, and `msoa ai`, the optimiser that picks the zip plan.
