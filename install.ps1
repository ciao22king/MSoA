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
# one PATH entry, which -NoPath skips. -NoModel keeps the trained MSoA-0.5B that
# ships with MSoA and downloads nothing, which is what a package manager wants.
#
# It runs on Windows PowerShell 2.0 and newer, so Windows XP SP3 can install from
# a checkout. Downloading needs TLS 1.2, which the .NET an XP machine can carry
# does not speak: there, use the checkout form.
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
  [switch]$NoModel,
  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

# The script is delivered either as a file (a checkout or a downloaded copy) or
# through "irm | iex", where there is no file at all. The PSScriptRoot variable
# exists from PowerShell 3.0 on; on the 2.0 that Windows XP and a stock Windows 7
# run, the invocation definition is the same answer.
$scriptRoot = ''
$definition = ''
try { $definition = [string]$MyInvocation.MyCommand.Definition } catch { $definition = '' }
if ($definition -and (Test-Path -LiteralPath $definition -PathType Leaf)) {
  $scriptRoot = Split-Path -Parent $definition
}
$fromFile = [bool]$scriptRoot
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
  foreach ($item in (Get-ChildItem -LiteralPath $SourceDirectory -Recurse | Where-Object { -not $_.PSIsContainer })) {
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

# Get-InstallerFile — System.Net.WebRequest, which every PowerShell from 2.0 on
# has. Invoke-WebRequest only exists from 3.0, and Windows XP cannot have it.
function Get-InstallerFile {
  param([string]$Uri, [string]$OutFile)

  # GitHub only speaks TLS 1.2 or newer. The .NET 4.5 an XP machine cannot run
  # is the first one with it, so this is best effort and a handshake failure is
  # reported as the download failure it is.
  try {
    $type = [System.Net.SecurityProtocolType]
    $names = [Enum]::GetNames($type)
    $wanted = @()
    if ($names -contains 'Tls12') { $wanted += 'Tls12' }
    if ($names -contains 'Tls11') { $wanted += 'Tls11' }
    if ($names -contains 'Tls') { $wanted += 'Tls' }
    if ($wanted.Count -gt 0) {
      [System.Net.ServicePointManager]::SecurityProtocol = [Enum]::Parse($type, ($wanted -join ', '))
    }
  }
  catch { }

  $request = [System.Net.WebRequest]::Create($Uri)
  $request.Timeout = 120000
  $request.ReadWriteTimeout = 120000
  $request.UserAgent = 'msoa-installer'
  $response = $request.GetResponse()
  $stream = $null
  $file = $null
  try {
    $stream = $response.GetResponseStream()
    $file = [System.IO.File]::Create($OutFile)
    $buffer = New-Object byte[] 8192
    while (($read = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
      $file.Write($buffer, 0, $read)
    }
  }
  finally {
    if ($file) { $file.Dispose() }
    if ($stream) { $stream.Dispose() }
    if ($response) { $response.Close() }
  }
}

# Expand-InstallerArchive — System.IO.Compression where .NET 4.5 is installed,
# and Explorer's own zip support otherwise, which is the Windows XP answer.
function Expand-InstallerArchive {
  param([string]$Path, [string]$Destination)

  if (-not (Test-Path -LiteralPath $Destination)) {
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
  }
  try {
    if (-not ('System.IO.Compression.ZipFile' -as [type])) {
      Add-Type -AssemblyName 'System.IO.Compression.FileSystem' -ErrorAction Stop
    }
    if ('System.IO.Compression.ZipFile' -as [type]) {
      [System.IO.Compression.ZipFile]::ExtractToDirectory($Path, $Destination)
      return
    }
  }
  catch { }

  $shell = New-Object -ComObject Shell.Application
  try {
    $folder = $shell.NameSpace($Path)
    $target = $shell.NameSpace($Destination)
    if (-not $folder -or -not $target) { throw 'Windows cannot open the downloaded archive as a zip file' }
    $expected = @($folder.Items()).Count
    $target.CopyHere($folder.Items(), 20)
    $deadline = (Get-Date).AddSeconds(120)
    while ((Get-Date) -lt $deadline) {
      if (@(Get-ChildItem -LiteralPath $Destination -Force -ErrorAction SilentlyContinue).Count -ge $expected) { break }
      Start-Sleep -Milliseconds 250
    }
  }
  finally {
    try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell) } catch { }
  }
}

try {
  $sourceRoot = ''
  $checkoutScripts = Join-Path (Join-Path $scriptRoot 'win') 'lib'
  if ($fromFile -and (Test-Path -LiteralPath $checkoutScripts)) {
    $sourceRoot = $scriptRoot
    Write-InstallerLine 'installing from this checkout'
  }
  elseif ($fromFile -and (Test-Path -LiteralPath (Join-Path (Join-Path $scriptRoot 'lib') 'msoa'))) {
    # A downloaded copy of the repository, not the checkout.
    $sourceRoot = $scriptRoot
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
      Get-InstallerFile -Uri $url -OutFile $archive
    }
    finally {
      $ProgressPreference = $previousProgress
    }
    Expand-InstallerArchive -Path $archive -Destination $temporary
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
    'for %%I in (pwsh.exe) do if not "%%~$PATH:I"=="" set "MSOAG_SHELL=pwsh.exe"',
    'if "%MSOAG_SHELL%"=="powershell.exe" if exist "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" set "MSOAG_SHELL=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"',
    ('"%MSOAG_SHELL%" -NoProfile -ExecutionPolicy Bypass -File "{0}" %*' -f $installedScript),
    'exit /b %ERRORLEVEL%'
  )
  Set-Content -LiteralPath $shim -Value $shimText -Encoding ASCII
  Write-InstallerLine ('installed msoa {0} into {1}' -f $version, $share)

  # MSoA-0.5B ships trained, so the optimiser works the moment the install ends.
  # This refreshes the weights from Hugging Face when there is a network and
  # says so plainly when there is not: either way the bundled model is there.
  # -NoModel skips the refresh entirely, for installs that must not touch the
  # network and are happy with the weights that ship in data/.
  $modelShell = $null
  if (Get-Command 'pwsh' -ErrorAction SilentlyContinue) { $modelShell = 'pwsh' }
  elseif (Get-Command 'powershell' -ErrorAction SilentlyContinue) { $modelShell = 'powershell' }
  if ($modelShell -and -not $NoModel) {
    $previousPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
      & $modelShell -NoProfile -ExecutionPolicy Bypass -File $installedScript ai --pull 2>&1 | Out-Null
      $modelCode = $LASTEXITCODE
    }
    finally {
      $ErrorActionPreference = $previousPreference
    }
    if ($modelCode -eq 0) {
      Write-InstallerLine 'MSoA-0.5B: trained model downloaded from Hugging Face'
    }
    else {
      Write-InstallerLine 'MSoA-0.5B: offline, using the bundled trained model'
    }
  }
  elseif ($NoModel) {
    Write-InstallerLine 'MSoA-0.5B: using the trained model that ships with MSoA'
  }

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
  # The default folder the CLI itself uses (win/lib/00-common.ps1 falls back
  # to the temp folder when LOCALAPPDATA is unset), so the message must not
  # print an empty base like "\MSoA\apps" on a machine without it.
  $localData = $env:LOCALAPPDATA
  if (-not $localData) { $localData = [System.Environment]::GetFolderPath('LocalApplicationData') }
  if (-not $localData) { $localData = [System.IO.Path]::GetTempPath() }
  Write-InstallerLine ('Translated apps go to {0}\MSoA\apps by default.' -f $localData)
}
finally {
  if (Test-Path -LiteralPath $temporary) {
    Remove-Item -LiteralPath $temporary -Recurse -Force -ErrorAction SilentlyContinue
  }
}
