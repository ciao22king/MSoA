$ErrorActionPreference = 'Stop'

# MSoA ships one release zip that holds both trees. The Windows side lives in
# MSoA-<version>\win, the launcher being win\bin\msoa.exe, which runs msoa.ps1
# next to it and passes arguments and the exit code through.
$toolsDir = Split-Path -Parent $MyInvocation.MyCommand.Definition

$packageArgs = @{
  packageName   = $env:ChocolateyPackageName
  fileType      = 'zip'
  url           = 'https://github.com/ciao22king/MSoA/releases/download/v0.1.2/msoa-0.1.2.zip'
  # sha256 of the msoa-0.1.2.zip attached to the v0.1.2 release.
  checksum      = 'd08b8eeb5743d8f2f51c2708edff8322ebabf20ac4357aad116e7df242ac4e2d'
  checksumType  = 'sha256'
  unzipLocation = $toolsDir
}

Install-ChocolateyZipPackage @packageArgs

# Chocolatey shims the .exe itself; this only makes sure the launcher came out
# of the zip where the manifest says it is.
$exe = Join-Path $toolsDir 'MSoA-0.1.2\win\bin\msoa.exe'
if (-not (Test-Path $exe)) {
  throw "msoa.exe was not found in the package zip ($exe)."
}
