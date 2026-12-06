# winget manifests for MSoA.
#
# winget cannot run a PowerShell script, so the Windows port is published as a
# zip of the checkout and installed as a portable package. That zip is the one
# asset these manifests expect:
#
#   git archive --format=zip --prefix=msoa-0.1.0/ -o msoa-0.1.0.zip v0.1.0
#
# At release time: attach that zip to the release, fill InstallerSha256 and
# ReleaseDate below, then
#
#   winget validate --manifest packaging/winget
#   winget install --manifest packaging/winget
#
# Nothing here is published to the winget repository yet: that needs the release
# first, and a pull request to microsoft/winget-pkgs.
PackageIdentifier: Ciao22King.MSoA
PackageVersion: 0.1.0
