$ErrorActionPreference = 'Stop'

# MSoA ships one release zip that holds both trees. The Windows side lives in
# MSoA-<version>\win, the launcher being win\bin\msoa.exe, which runs msoa.ps1
# next to it and passes arguments and the exit code through.
$toolsDir = Split-Path -Parent $MyInvocation.MyCommand.Definition

$packageArgs = @{
  packageName   = $env:ChocolateyPackageName
  fileType      = 'zip'
  url           = 'https://github.com/ciao22king/MSoA/releases/download/v0.1.2/msoa-0.1.2.zip'
  # Placeholder: replace with the sha256 of msoa-0.1.2.zip printed by the
  # windows-package run. The digest above belonged to 0.1.1.
  checksum      = 'FILL_AFTER_RELEASE_SHA256_OF_MSOA_0_1_2_ZIP'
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
