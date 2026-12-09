# MSoA setup for Windows — the one entry point a package manager calls.
#
#   winget install --manifest packaging\winget
#   setup.bat                     (double-click: same as below, with a window)
#   powershell -ExecutionPolicy Bypass -File .\setup.ps1 -Silent
#
# It puts MSoA under <prefix>\share\msoa, writes <prefix>\bin\msoa.cmd and adds
# <prefix>\bin to the user PATH. No administrator, nothing outside the prefix.
# Running it twice is safe. The work itself is install.ps1: this script finds the
# one beside it, or downloads it, and hands it the same answers.
#
# Options:
#   -Prefix DIR   install there (default: %LOCALAPPDATA%\MSoA)
#   -Ref REF      branch or tag to install (default: main)
#   -Silent       install without printing the running commentary
#   -NoPath       leave the user PATH alone
#   -NoModel      keep the MSoA-0.5B that ships with MSoA, download nothing
#   -Uninstall    remove an installation made here, and nothing else
#   -Force        do not ask before uninstalling
#
# Runs on Windows PowerShell 2.0 and newer, like install.ps1.

[CmdletBinding()]
param(
  [string]$Prefix = '',
  [string]$Ref = '',
  [switch]$Silent,
  [switch]$NoPath,
  [switch]$NoModel,
  [switch]$Uninstall,
  [switch]$Force
)

$ErrorActionPreference = 'Stop'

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
$Prefix = $Prefix.TrimEnd('\', '/')

$share = Join-Path (Join-Path $Prefix 'share') 'msoa'
$binDir = Join-Path $Prefix 'bin'
$shim = Join-Path $binDir 'msoa.cmd'

function Write-SetupLine {
  param([string]$Text)
  if (-not $Silent) { Write-Host $Text }
}

function Remove-FromUserPath {
  param([string]$Directory)
  $userPath = [System.Environment]::GetEnvironmentVariable('Path', 'User')
  if (-not $userPath) { return }
  $kept = @()
  $removed = $false
  foreach ($entry in ($userPath -split ';')) {
    if (-not $entry) { continue }
    if ($entry.TrimEnd('\', '/') -ieq $Directory.TrimEnd('\', '/')) { $removed = $true; continue }
    $kept += $entry
  }
  if (-not $removed) { return }
  [System.Environment]::SetEnvironmentVariable('Path', ($kept -join ';'), 'User')
  Write-SetupLine ('removed {0} from the user PATH' -f $Directory)
}

# --- Uninstall ----------------------------------------------------------------
if ($Uninstall) {
  $present = (Test-Path -LiteralPath $share) -or (Test-Path -LiteralPath $shim)
  if (-not $present) {
    Write-SetupLine ('Nothing installed under {0}.' -f $Prefix)
    exit 0
  }
  if (-not $Force -and -not $Silent) {
    $answer = Read-Host ('Remove {0} and {1}? [y/N]' -f $share, $shim)
    if ($answer -notmatch '^(y|Y|yes|YES|Yes)$') {
      Write-SetupLine 'Left as it is.'
      exit 1
    }
  }
  if (Test-Path -LiteralPath $share) { Remove-Item -LiteralPath $share -Recurse -Force }
  if (Test-Path -LiteralPath $shim) { Remove-Item -LiteralPath $shim -Force }
  if ((Test-Path -LiteralPath $binDir) -and (@(Get-ChildItem -LiteralPath $binDir -Force).Count -eq 0)) {
    Remove-Item -LiteralPath $binDir -Force
  }
  if (-not $NoPath) { Remove-FromUserPath -Directory $binDir }
  Write-SetupLine ('Removed {0}.' -f $share)
  Write-SetupLine 'Translated apps under %LOCALAPPDATA%\MSoA were left alone.'
  exit 0
}

# --- Where this script is -----------------------------------------------------
$scriptRoot = ''
$definition = ''
try { $definition = [string]$MyInvocation.MyCommand.Definition } catch { $definition = '' }
if ($definition -and (Test-Path -LiteralPath $definition -PathType Leaf)) {
  $scriptRoot = Split-Path -Parent $definition
}

# Get-SetupFile — System.Net.WebRequest, which PowerShell 2.0 has and
# Invoke-WebRequest (3.0) is not guaranteed to be.
function Get-SetupFile {
  param([string]$Uri, [string]$OutFile)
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
  $request.UserAgent = 'msoa-setup'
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

# --- Find install.ps1: beside this script, or from the repository -------------
$installer = ''
$temporary = ''
if ($scriptRoot -and (Test-Path -LiteralPath (Join-Path $scriptRoot 'install.ps1'))) {
  $installer = Join-Path $scriptRoot 'install.ps1'
}
else {
  $temporary = Join-Path ([System.IO.Path]::GetTempPath()) ('msoa-setup-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
  New-Item -ItemType Directory -Path $temporary -Force | Out-Null
  $installer = Join-Path $temporary 'install.ps1'
  Write-SetupLine ('Fetching install.ps1 from {0} ({1})' -f $repository, $Ref)
  $url = 'https://raw.githubusercontent.com/{0}/{1}/install.ps1' -f $repository, $Ref
  try {
    Get-SetupFile -Uri $url -OutFile $installer
  }
  catch {
    Get-SetupFile -Uri ('https://raw.githubusercontent.com/{0}/main/install.ps1' -f $repository) -OutFile $installer
  }
}

# --- Install ------------------------------------------------------------------
$arguments = @{ Prefix = $Prefix; Ref = $Ref }
if ($NoPath) { $arguments['NoPath'] = $true }
if ($NoModel) { $arguments['NoModel'] = $true }
if ($Force) { $arguments['Force'] = $true }

Write-SetupLine ('MSoA setup - {0}' -f $Prefix)
$setupFailed = $false
try {
  if ($Silent) { & $installer @arguments 2>&1 | Out-Null }
  else { & $installer @arguments }
}
catch {
  # A terminating error in install.ps1 (throw, exit 1) does not set
  # $LASTEXITCODE for a script the way a native command does, so the
  # check after the finally block used to report success. Capture the
  # failure here, where $? and the error record still describe it.
  $setupFailed = $true
  Write-Host ('msoa-setup: {0} failed: {1}' -f $installer, $_.Exception.Message)
}
finally {
  if ($temporary -and (Test-Path -LiteralPath $temporary)) {
    Remove-Item -LiteralPath $temporary -Recurse -Force -ErrorAction SilentlyContinue
  }
}

if ($setupFailed) { exit 1 }
if (-not $?) { exit 1 }
$code = $LASTEXITCODE
if ($code -ne $null -and $code -ne 0) {
  Write-Host ('msoa-setup: {0} failed with exit code {1}' -f $installer, $code)
  exit $code
}
exit 0
