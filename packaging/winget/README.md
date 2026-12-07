# winget manifests for MSoA

Three manifests: the version, the default locale, and the installer. They are
filled in for the v0.1.0 release, and nothing here needs an attached asset: the
installer URL is the tag's own source archive, whose digest is stable.

    InstallerUrl: https://github.com/ciao22king/MSoA/archive/refs/tags/v0.1.0.zip
    InstallerSha256: 317D222113083086D2A659ED8983421E603A1FA83833D637C1CC5847C9B2338E

The archive unpacks to `MSoA-0.1.0/`, and `win\bin\msoa.cmd` is the command winget
puts on PATH as `msoa`.

## Publishing

    winget validate --manifest packaging/winget
    winget install --manifest packaging/winget

Then fork `microsoft/winget-pkgs`, put the three files under
`manifests/c/Ciao22King/MSoA/0.1.0/`, and open the pull request.

A new version is a new directory: change `PackageVersion` in all three files,
point `InstallerUrl` at the new tag's archive, and take its sha256 with
`shasum -a 256` (or `sha256sum`).

## The script route

winget can also run `setup.ps1` instead of unpacking a zip:

    InstallerType: script
    ScriptType: powershell
    InstallerUrl: https://github.com/ciao22king/MSoA/releases/download/v0.1.0/setup.ps1
    InstallerSha256: <sha256 of that file>
    InstallerSwitches:
      Silent: -Silent -NoModel
      SilentWithProgress: -NoModel

That route needs `setup.ps1` attached to the release as an asset; the zip route
above does not, which is why it is the one filled in.

## The portable zip asset

The package will use the `msoa-<version>.zip` asset of the release as its
`InstallerUrl`: that archive is the whole tree with `win\bin\msoa.exe` in it, so
the nested portable file is the exe rather than `msoa.cmd`. Its `InstallerSha256`
is the digest `certutil -hashfile msoa-<version>.zip SHA256` prints in the log of
the `MSoA Windows package` workflow, which builds the exe and the zip. The
manifests here stay at 0.1.0 until the release that carries that asset exists.
