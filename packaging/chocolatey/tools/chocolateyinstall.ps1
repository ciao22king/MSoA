$ErrorActionPreference = 'Stop'

# MSoA ships one release zip that holds both trees. The Windows side lives in
# MSoA-<version>\win, the launcher being win\bin\msoa.exe, which runs msoa.ps1
# next to it and passes arguments and the exit code through.
$toolsDir = Split-Path -Parent $MyInvocation.MyCommand.Definition

$packageArgs = @{
  packageName   = $env:ChocolateyPackageName
  fileType      = 'zip'
  url           = 'https://github.com/ciao22king/MSoA/releases/download/v0.1.5/msoa-0.1.5.zip'
  # sha256 of the msoa-0.1.5.zip attached to the v0.1.5 release.
  checksum      = '1f1171031ac873a6400e69b96997dacc45171d622cd7d4d769a91bdc22b7d11a'
  checksumType  = 'sha256'
  unzipLocation = $toolsDir
}

Install-ChocolateyZipPackage @packageArgs

# Chocolatey shims the .exe itself; this only makes sure the launcher came out
# of the zip where the manifest says it is.
$exe = Join-Path $toolsDir 'MSoA-0.1.5\win\bin\msoa.exe'
if (-not (Test-Path $exe)) {
  throw "msoa.exe was not found in the package zip ($exe)."
}
