# MSoA for Windows — installer.
#
#   irm https://raw.githubusercontent.com/ciao22king/MSoA/main/install.ps1 | iex
#
# or, from a checkout:
#
#   powershell -ExecutionPolicy Bypass -File .\install.ps1 -Prefix "$env:LOCALAPPDATA\MSoA"
#
# It installs into the user's own folder, needs no administrator, and puts a
# msoa.cmd on the user PATH. Nothing outside the prefix is written except that
# one PATH entry, which -NoPath skips.
#
# Files land in:
#   <prefix>\share\msoa\bin       msoa.ps1
#   <prefix>\share\msoa\lib       the commands
#   <prefix>\share\msoa\data      the Windows build table
#   <prefix>\share\msoa\VERSION   the release tag this install came from
#   <prefix>\bin\msoa.cmd         the shim

[CmdletBinding()]
param(
  [string]$Prefix = '',
  [string]$Ref = '',
  [switch]$Force,
  [switch]$NoPath,
  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

# The script is delivered either as a file (a checkout or a downloaded copy) or
# through "irm | iex", where there is no file and no $PSScriptRoot.
$fromFile = [bool]$PSScriptRoot
$repository = 'ciao22king/MSoA'
if ($env:MSOA_REPO) { $repository = $env:MSOA_REPO }

if (-not $Ref) {
  if ($env:MSOA_REF) { $Ref = $env:MSOA_REF } else { $Ref = 'main' }
}
if (-not $Prefix) {
  if ($env:MSOA_PREFIX) { $Prefix = $env:MSOA_PREFIX }
  elseif ($env:LOCALAPPDATA) { $Prefix = Join-Path $env:LOCALAPPDATA 'MSoA' }
  else { $Prefix = Join-Path ([System.IO.Path]::GetTempPath()) 'msoa' }
}

function Write-InstallerLine {
  param([string]$Text)
  Write-Host $Text
}

$share = Join-Path (Join-Path $Prefix 'share') 'msoa'
$binDir = Join-Path $Prefix 'bin'
$shim = Join-Path $binDir 'msoa.cmd'

Write-InstallerLine ('MSoA for Windows - installing into {0}' -f $Prefix)
Write-InstallerLine ('source: {0} ({1})' -f $repository, $Ref)
if ($DryRun) { Write-InstallerLine 'dry run: nothing will be written' }

$temporary = Join-Path ([System.IO.Path]::GetTempPath()) ('msoa-install-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))

function Copy-Tree {
  param([string]$SourceDirectory, [string]$TargetDirectory)
  if (-not (Test-Path -LiteralPath $SourceDirectory)) { return 0 }
  if (-not (Test-Path -LiteralPath $TargetDirectory)) {
    New-Item -ItemType Directory -Path $TargetDirectory -Force | Out-Null
  }
  $count = 0
  foreach ($item in (Get-ChildItem -LiteralPath $SourceDirectory -Recurse -File)) {
    $relative = $item.FullName.Substring($SourceDirectory.Length).TrimStart('\', '/')
    $target = Join-Path $TargetDirectory $relative
    $parent = Split-Path -Parent $target
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
      New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    Copy-Item -LiteralPath $item.FullName -Destination $target -Force
    $count++
  }
  return $count
}

try {
  $sourceRoot = ''
  $checkoutScripts = Join-Path (Join-Path $PSScriptRoot 'win') 'lib'
  if ($fromFile -and (Test-Path -LiteralPath $checkoutScripts)) {
    $sourceRoot = $PSScriptRoot
    Write-InstallerLine 'installing from this checkout'
  }
  elseif ($fromFile -and (Test-Path -LiteralPath (Join-Path (Join-Path $PSScriptRoot 'lib') 'msoa'))) {
    # A downloaded copy of the repository, not the checkout.
    $sourceRoot = $PSScriptRoot
  }
  else {
    $url = 'https://codeload.github.com/{0}/zip/{1}' -f $repository, $Ref
    Write-InstallerLine ('downloading {0}' -f $url)
    if ($DryRun) {
      Write-InstallerLine 'dry run: would download the repository archive and copy it here'
      return
    }
    New-Item -ItemType Directory -Path $temporary -Force | Out-Null
    $archive = Join-Path $temporary 'msoa.zip'
    $previousProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
      Invoke-WebRequest -Uri $url -OutFile $archive -UseBasicParsing -TimeoutSec 120
    }
    finally {
      $ProgressPreference = $previousProgress
    }
    Expand-Archive -LiteralPath $archive -DestinationPath $temporary -Force
    $expanded = Get-ChildItem -LiteralPath $temporary -Directory | Where-Object { $_.Name -like 'MSoA-*' } | Select-Object -First 1
    if (-not $expanded) { throw 'the downloaded archive does not look like MSoA' }
    $sourceRoot = $expanded.FullName
  }

  $winDir = Join-Path $sourceRoot 'win'
  $winBin = Join-Path $winDir 'bin'
  $winLib = Join-Path $winDir 'lib'
  $dataDir = Join-Path $sourceRoot 'data'
  if (-not (Test-Path -LiteralPath $winLib)) { throw ('cannot find the MSoA scripts under {0}' -f $sourceRoot) }

  if ($DryRun) {
    Write-InstallerLine ('would copy {0} -> {1}' -f $winLib, (Join-Path $share 'lib'))
    Write-InstallerLine ('would copy {0} -> {1}' -f $winBin, (Join-Path $share 'bin'))
    Write-InstallerLine ('would write {0}' -f $shim)
    return
  }

  if (Test-Path -LiteralPath $share) { Remove-Item -LiteralPath $share -Recurse -Force }
  New-Item -ItemType Directory -Path $share -Force | Out-Null
  [void](Copy-Tree -SourceDirectory $winLib -TargetDirectory (Join-Path $share 'lib'))
  [void](Copy-Tree -SourceDirectory $winBin -TargetDirectory (Join-Path $share 'bin'))
  if (Test-Path -LiteralPath $dataDir) {
    [void](Copy-Tree -SourceDirectory $dataDir -TargetDirectory (Join-Path $share 'data'))
  }

  # The version is the release tag that was installed, not something the code
  # decides for itself.
  $version = 'dev'
  if ($Ref -match '^v?[0-9]+\.[0-9]+') { $version = ($Ref -replace '^v', '') }
  Set-Content -LiteralPath (Join-Path $share 'VERSION') -Value $version -Encoding ASCII

  if (-not (Test-Path -LiteralPath $binDir)) { New-Item -ItemType Directory -Path $binDir -Force | Out-Null }
  $installedScript = Join-Path (Join-Path $share 'bin') 'msoa.ps1'
  $shimText = @(
    '@echo off',
    'rem MSoA for Windows - installed by install.ps1',
    'setlocal',
    'set "MSOAG_SHELL=powershell.exe"',
    'where pwsh.exe >nul 2>nul && set "MSOAG_SHELL=pwsh.exe"',
    ('"%MSOAG_SHELL%" -NoProfile -ExecutionPolicy Bypass -File "{0}" %*' -f $installedScript),
    'exit /b %ERRORLEVEL%'
  )
  Set-Content -LiteralPath $shim -Value $shimText -Encoding ASCII
  Write-InstallerLine ('installed msoa {0} into {1}' -f $version, $share)

  if (-not $NoPath) {
    $userPath = [System.Environment]::GetEnvironmentVariable('Path', 'User')
    if (-not $userPath) { $userPath = '' }
    $entries = @($userPath -split ';' | Where-Object { $_ })
    $already = $false
    foreach ($entry in $entries) {
      if ($entry.TrimEnd('\') -ieq $binDir.TrimEnd('\')) { $already = $true; break }
    }
    if ($already) {
      Write-InstallerLine ('PATH already contains {0}' -f $binDir)
    }
    else {
      $newPath = (@($entries) + $binDir) -join ';'
      [System.Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
      Write-InstallerLine ('added {0} to the user PATH; open a new terminal to pick it up' -f $binDir)
    }
    $env:Path = $env:Path + ';' + $binDir
  }

  Write-InstallerLine ''
  Write-InstallerLine 'Next:'
  Write-InstallerLine ('  "{0}" version' -f $shim)
  Write-InstallerLine ('  "{0}" doctor' -f $shim)
  Write-InstallerLine ('  "{0}" online' -f $shim)
  Write-InstallerLine ''
  Write-InstallerLine ('Translated apps go to {0}\MSoA\apps by default.' -f $env:LOCALAPPDATA)
}
finally {
  if (Test-Path -LiteralPath $temporary) {
    Remove-Item -LiteralPath $temporary -Recurse -Force -ErrorAction SilentlyContinue
  }
}
