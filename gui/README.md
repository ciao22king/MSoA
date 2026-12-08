# MSoA desktop app

A window over the `msoa` command line. It does not reimplement anything: every
screen runs the CLI and shows what came back, so there is one implementation of
the compatibility logic and this is a viewer for it.

Tauri 2 with React 19 and TypeScript. The look lives in `src/styles/tokens.css`
and one CSS module per component; there is no component library, no Tailwind and
no runtime font download (Inter, Fraunces and JetBrains Mono are bundled in
`src/fonts/`).

## Development

You need Node 20 or newer, the Rust toolchain, and the Tauri system
dependencies for your platform (`libwebkit2gtk-4.1-dev`, `libgtk-3-dev`,
`libayatana-appindicator3-dev`, `librsvg2-dev` and `build-essential` on Linux).

```sh
cd gui
npm ci
npm run tauri dev
```

`npm run dev` alone starts the Vite server in a browser: every screen works,
but there is no bridge, so the System card says the CLI is unavailable and
settings fall back to `localStorage`.

The palette is checked, not assumed: `node scripts/contrast.mjs` reads
`src/styles/tokens.css`, prints the WCAG ratio of every text/background pair of
both themes and exits 1 under 4.5:1 (3:1 for large text).

## Build

```sh
cd gui
npm ci
npm run build      # tsc --noEmit && vite build
npx tauri build    # the app and its installer
```

Artifacts land in `gui/src-tauri/target/release/bundle/`:

| Platform | Path | Format |
| --- | --- | --- |
| Windows | `bundle/nsis/*.exe` | NSIS installer, per user |
| macOS | `bundle/dmg/*.dmg` | disk image |

## Where the downloads come from

`.github/workflows/gui.yml` builds all three on a push that touches `gui/**`, on
a tag `v*`, or by hand from the Actions tab. Each run uploads
`MSoA-windows-x64`, `MSoA-macos-x64` and `MSoA-macos-arm64` as artifacts, and a
run for a tag first refuses a tag that disagrees with the bundle version.

The installers people download are on that tag's release,
[github.com/ciao22king/MSoA/releases](https://github.com/ciao22king/MSoA/releases):
the workflow attaches them with `gh release upload`, renamed with the version read
from `tauri.conf.json` so each says which machine it is for:
`MSoA-<version>-windows-x64-setup.exe`, `MSoA-<version>-macos-x64.dmg`,
`MSoA-<version>-macos-arm64.dmg`. The artifacts are the same files, kept 90 days;
the release is the copy that stays.

macOS builds are signed ad hoc, not notarised. The first time you open the app,
Gatekeeper will refuse it: right-click the app, choose **Open**, then **Open** in
the dialog, or use System Settings → Privacy & Security → **Open Anyway**.
Windows builds are unsigned too, so SmartScreen shows "Windows protected your PC":
choose **More info** → **Run anyway**.

## How it talks to the CLI

`src-tauri/src/cli.rs` finds `msoa` — the path in Settings, then `PATH`, then
`/usr/local/bin/msoa` and `/opt/homebrew/bin/msoa` on macOS,
`%LOCALAPPDATA%\MSoA\msoa.exe` on Windows, then this checkout — and runs it with
`std::process::Command`, never through a shell. Each line arrives as a
`msoa://output` event and the end as `msoa://done` with the exit code (124 when
the run was stopped). `MSOA_LANG` comes from the language in Settings, and a data
directory typed there becomes the CLI's own `MSOAg_DATA` / `MSOA_DATA` override.

The three screens that drive it: Scan runs `msoa compat <path> --json` and reads that
report, Translate runs `msoa translate <app> --output <folder>` and takes the
`output` and `report` paths from its own field lines, and Run lists the apps in
the CLI's registry (`apps.tsv` in the data folder) and launches one through the
same pipes — `msoa run` re-translates, so there is no CLI command to launch a copy.
Pickers are Tauri's dialog plugin; Reveal is the opener plugin.

The other five read what the CLI exposes, and nothing else: Libraries parses
`msoa libraries` / `msoa frameworks`, Plugins edits the `plugins.tsv` the CLI
runs and checks it with `msoa plugins check`, AI runs `msoa ai --dry-run` and
`--pull`, Updates uses `update` / `update-all` / `sysupdate`, and History lists
the report files under `reports` in the CLI's data folder.

Settings are one JSON file, `settings.json`, in the app config folder
(`%APPDATA%\com.ciao22king.msoa` on Windows,
`~/Library/Application Support/com.ciao22king.msoa` on macOS).

## Icons

`src-tauri/icons/icon.svg` is the source of truth:

```sh
cd gui
npm run icons               # SVG -> icons/app-icon.png with sharp
npx tauri icon src-tauri/icons/app-icon.png
```
