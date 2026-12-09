# Packaging

MSoA has no dependencies: bash 3.2 and the BSD userland on macOS, PowerShell on
Windows. Every package manager therefore only has to put the tree somewhere and
link one command, and that is what the setup scripts do.

## setup.sh, setup.ps1 and setup.bat

    bash setup.sh --prefix DIR --no-model --no-path
    powershell -ExecutionPolicy Bypass -File setup.ps1 -Silent -NoModel

They install DIR/share/msoa and link DIR/bin/msoa (plus %LOCALAPPDATA%\MSoA and
msoa.cmd on Windows). They never ask for sudo. --no-model keeps a package
install off the network. --uninstall removes exactly what was installed.
setup.bat only finds a PowerShell.

## Where MSoA is published

| Channel | Command | State |
| --- | --- | --- |
| Homebrew tap | `brew install ciao22king/msoa/msoa` | live, v0.1.5 |
| winget | `winget install Ciao22King.MSoA` | PR microsoft/winget-pkgs#499218, waiting for a moderator |
| Scoop | `scoop bucket add msoa https://github.com/ciao22king/scoop-msoa` then `scoop install msoa` | live, v0.1.5 |
| Chocolatey | `choco install msoa` | package in packaging/chocolatey, needs an API key to push |
| MacPorts | `sudo port install msoa` | Portfile in packaging/macports, not submitted yet |

Every channel points at the same release: the source archive of the tag for
macOS, and the `msoa-<version>.zip` asset for Windows.
The v0.1.5 assets are `msoa-0.1.5.zip` (`1f1171031ac873a6400e69b96997dacc45171d622cd7d4d769a91bdc22b7d11a`), `MSoA-0.1.5-windows-x64-setup.exe` (`1e49138e2e78074a64054cf4588a1d6d6e5284c0a6c5dac7c8ed3fc015ff8c30`), `MSoA-0.1.5-macos-x64.dmg` (`8c38b9124713946d6334ba22e3dde4124651d6063cb1a33a2d2522f68993f493`), `MSoA-0.1.5-macos-arm64.dmg` (`0994ee2932d1857daaf3cdc7b794c687fe456d63172a1c69e7c59b23c99a3d30`), and the source tarball (`e9b9d05511464df29e6bca7bb5ffd41637c72be0af6612d22fa4b87037d38564`).

## A new release, per channel

- **Homebrew** — `url` and `sha256` in Formula/msoa.rb of the tap
  (ciao22king/homebrew-msoa), and the copy in packaging/homebrew/msoa.rb. The
  digest is `shasum -a 256` of
  `https://github.com/ciao22king/MSoA/archive/refs/tags/<tag>.tar.gz`.
- **winget** — the three manifests in packaging/winget: new folder under
  `manifests/c/Ciao22King/MSoA/<version>/` with the zip's URL and SHA256, then
  `winget validate` and a PR.
- **Scoop** — `version`, `url`, `hash`, `extract_dir` in bucket/msoa.json of
  ciao22king/scoop-msoa. The hash is the sha256 of `msoa-<version>.zip`; the
  `autoupdate` block takes the next version once its zip exists.
- **Chocolatey** — `version` in msoa.nuspec, and `url`, `checksum` and the
  `MSoA-<version>` path in tools/chocolateyinstall.ps1, then `choco pack` and
  `choco push`.
- **MacPorts** — `github.setup`, `rmd160`, `sha256` and `size` in
  packaging/macports/Portfile, then a PR to macports-ports.

The zip itself is built by the windows-package workflow: it compiles
`win/launcher/msoa.c` on a Windows runner and attaches `msoa-<version>.zip` to
the release of the tag. A version is only publishable once that asset exists.
