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
| Homebrew tap | `brew install ciao22king/msoa/msoa` | live, v0.1.1 |
| winget | `winget install Ciao22King.MSoA` | PR microsoft/winget-pkgs#499218, waiting for a moderator |
| Scoop | `scoop bucket add msoa https://github.com/ciao22king/scoop-msoa` then `scoop install msoa` | live, v0.1.1 |
| Chocolatey | `choco install msoa` | package in packaging/chocolatey, needs an API key to push |
| MacPorts | `sudo port install msoa` | Portfile in packaging/macports, not submitted yet |

Every channel points at the same release: the source archive of the tag for
macOS, and the `msoa-<version>.zip` asset for Windows.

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
