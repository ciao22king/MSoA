# MSoA for Windows — shared helpers.
#
# Everything under win/lib has to load and run on the Windows PowerShell a
# machine actually has: 2.0 on Windows XP SP3 and a stock Windows 7, 3.0 on
# Windows 8, 4.0 on Windows 8.1, 5.1 on Windows 10 and 11 — and on PowerShell 7
# on Windows, Linux and macOS, because the test suite runs the same files on
# Linux. That rules out the ternary operator, the null-coalescing operators,
# -AsHashtable, the [ordered] and [pscustomobject] accelerators, the JSON
# cmdlets, Invoke-WebRequest, Get-CimInstance, PowerShell classes and an
# unguarded $IsWindows. 05-compat.ps1 carries the stand-ins for each.

$script:MsoaProgram = 'msoa'
$script:MsoaTagline = 'MSoA - More Support of Apps'
$script:MsoaVersion = 'dev'

# Windows is the host this port targets; tests and unsupported hosts say so.
$script:MsoaIsWindows = $true
if ($PSVersionTable.PSVersion.Major -ge 6) {
  $script:MsoaIsWindows = [bool]$IsWindows
}

$script:MsoaReport = ''
$script:MsoaLastReport = ''
$script:MsoaCleanupPaths = New-Object System.Collections.ArrayList
$script:MsoaMaxReports = 30

# The translation catalogue in use: one file per language, read once.
$script:MsoaCatalogue = $null
$script:MsoaCatalogueLang = ''

# ---------------------------------------------------------------------------
# context
# ---------------------------------------------------------------------------

# Initialize-MsoaContext — called once by bin/msoa.ps1 before the first command.
function Initialize-MsoaContext {
  if (-not $script:MsoaRoot) {
    $script:MsoaRoot = (Get-Location).Path
  }

  $version = $env:MSOA_VERSION
  if (-not $version) {
    $file = Join-Path $script:MsoaRoot 'VERSION'
    if (Test-Path -LiteralPath $file -PathType Leaf) {
      $version = [System.IO.File]::ReadAllText($file)
    }
  }
  if (-not $version) {
    $version = 'dev'
  }
  $version = $version.Trim()
  if ($version -match '^[vV][0-9]') {
    $version = $version.Substring(1)
  }
  $script:MsoaVersion = $version

  $script:MsoaDataDir = Resolve-MsoaDataDir
  $script:MsoaStateDir = Get-MsoaStateDir
  $script:MsoaDefaultOutput = Get-MsoaDefaultOutput

  # Both the data directory and the language can change between calls; the
  # catalogue is read again by the next line that needs it, and a console that
  # cannot carry the script of the chosen language is switched to UTF-8 once.
  $script:MsoaCatalogue = $null
  $script:MsoaCatalogueLang = ''
  if ((Get-MsoaLang) -ne 'en') {
    Set-MsoaConsoleEncoding
  }
}

# The data directory (the Windows build table) sits next to the installation,
# one level up in a checkout.
function Resolve-MsoaDataDir {
  if ($env:MSOA_DATA) { return $env:MSOA_DATA }
  $candidates = @(
    (Join-Path $script:MsoaRoot 'data'),
    (Join-Path (Split-Path -Parent $script:MsoaRoot) 'data'),
    (Join-Path (Split-Path -Parent (Split-Path -Parent $script:MsoaRoot)) 'data')
  )
  foreach ($dir in $candidates) {
    if ($dir -and (Test-Path -LiteralPath (Join-Path $dir 'win-builds.tsv') -PathType Leaf)) {
      return $dir
    }
  }
  if ($candidates.Count -gt 0) { return $candidates[0] }
  return $script:MsoaRoot
}

function Get-MsoaStateDir {
  if ($env:MSOA_STATE_DIR) { return $env:MSOA_STATE_DIR }
  $base = $env:LOCALAPPDATA
  if (-not $base) {
    $base = Join-Path ([System.IO.Path]::GetTempPath()) 'msoa-state'
  }
  return (Join-Path $base 'MSoA')
}

# Where translated copies are written. On Windows the nearest equivalent of
# ~/Applications is the per-user local app data folder, not Program Files:
# nothing here needs an administrator.
function Get-MsoaDefaultOutput {
  if ($env:MSOA_DEFAULT_OUTPUT) { return $env:MSOA_DEFAULT_OUTPUT }
  $base = $env:LOCALAPPDATA
  if (-not $base) {
    $base = Join-Path ([System.IO.Path]::GetTempPath()) 'msoa-apps'
  }
  return (Join-Path $base 'MSoA\apps')
}

# ---------------------------------------------------------------------------
# output
# ---------------------------------------------------------------------------

function Write-MsoaPaint {
  param(
    [string]$Text = '',
    [string]$Colour = ''
  )
  if ($env:NO_COLOR -or -not $Colour) {
    Write-Host $Text
    return
  }
  $map = @{
    red    = 'Red'
    green  = 'Green'
    yellow = 'Yellow'
    blue   = 'Cyan'
    dim    = 'DarkGray'
    bold   = 'White'
  }
  if ($map.ContainsKey($Colour)) {
    Write-Host $Text -ForegroundColor $map[$Colour]
  }
  else {
    Write-Host $Text
  }
}

# ---------------------------------------------------------------------------
# the catalogues
# ---------------------------------------------------------------------------
#
# data/i18n/<lang>.tsv holds one English line per row, a tab, its translation.
# The files belong to macOS and are not copied here: both ports read the same
# ones, and tools/i18n-build.sh regenerates them. The key is the whole English
# line, prefixes included in the row, never a fragment of it, so a line the
# catalogue does not hold stays English -- that is the contract, not a gap.

# Get-MsoaLang — the language the catalogues are read in: MSOA_LANG, then the
# locale variables, then (on Windows, when none is set) the UI language. The
# mapping is the one msoa_lang() uses on the macOS side: it, IT, it_IT, it-IT and
# ja, JA, ja_JP, ja-JP pick a catalogue, anything else is English.
function Get-MsoaLang {
  $tag = ''
  foreach ($name in @('MSOA_LANG', 'LC_ALL', 'LC_MESSAGES', 'LANG')) {
    $value = [Environment]::GetEnvironmentVariable($name)
    if ($value) { $tag = [string]$value; break }
  }
  if (-not $tag -and $script:MsoaIsWindows) {
    # Windows XP's PowerShell 2.0 has no CurrentUICulture on every thread; a
    # host that cannot answer simply stays English.
    try {
      $tag = [string][System.Threading.Thread]::CurrentThread.CurrentUICulture.TwoLetterISOLanguageName
    }
    catch {
      $tag = ''
    }
  }
  if (-not $tag) { return 'en' }
  $upper = $tag.ToUpperInvariant()
  if ($upper -eq 'IT' -or $upper.StartsWith('IT_', [System.StringComparison]::Ordinal) -or
      $upper.StartsWith('IT-', [System.StringComparison]::Ordinal)) { return 'it' }
  if ($upper -eq 'JA' -or $upper.StartsWith('JA_', [System.StringComparison]::Ordinal) -or
      $upper.StartsWith('JA-', [System.StringComparison]::Ordinal)) { return 'ja' }
  return 'en'
}

# Read-MsoaCatalogue <lang> — the catalogue for that language, read once and
# kept in $script:MsoaCatalogue. A file that is missing or unreadable is an
# empty catalogue and never an error: the caller then keeps the English line.
function Read-MsoaCatalogue {
  param([string]$Lang = '')

  if (-not $Lang) { $Lang = Get-MsoaLang }
  if ($script:MsoaCatalogue -and $script:MsoaCatalogueLang -eq $Lang) {
    return $script:MsoaCatalogue
  }

  # Ordinal, case-sensitive keys: "Result" and "result" are different lines, the
  # same way awk compares them on the macOS side.
  $table = New-Object -TypeName System.Collections.Hashtable -ArgumentList @([System.StringComparer]::Ordinal)
  $script:MsoaCatalogue = $table
  $script:MsoaCatalogueLang = $Lang
  if ($Lang -eq 'en') { return $table }

  $dataDir = $script:MsoaDataDir
  if (-not $dataDir) { $dataDir = Resolve-MsoaDataDir }
  $path = Join-Path $dataDir (Join-Path 'i18n' ($Lang + '.tsv'))
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $table }

  $lines = @()
  try {
    # ReadAllLines with an explicit UTF-8 encoding: Windows PowerShell 2.0 would
    # otherwise read the Japanese catalogue in the ANSI code page.
    $lines = [System.IO.File]::ReadAllLines($path, [System.Text.Encoding]::UTF8)
  }
  catch {
    return $table
  }

  foreach ($line in $lines) {
    if (-not $line) { continue }
    if ($line.StartsWith('#')) { continue }
    # Only the first tab separates the two fields; a row without one is ignored
    # instead of guessed at.
    $tab = $line.IndexOf([char]9)
    if ($tab -lt 1) { continue }
    $table[$line.Substring(0, $tab)] = $line.Substring($tab + 1)
  }
  return $table
}

# ConvertTo-MsoaMessage <line> — the same line in the current language, or the
# line itself when the catalogue does not hold it.
function ConvertTo-MsoaMessage {
  param([string]$Text = '')

  if (-not $Text) { return $Text }
  $lang = Get-MsoaLang
  if ($lang -eq 'en') { return $Text }
  $catalogue = Read-MsoaCatalogue -Lang $lang
  if ($catalogue -and $catalogue.ContainsKey($Text)) { return [string]$catalogue[$Text] }
  return $Text
}

# Set-MsoaConsoleEncoding — a PowerShell 2.0 console is not UTF-8, so Japanese
# would arrive as "?". Called only when the language is not English, and a host
# that refuses the change is left with the encoding it started with.
function Set-MsoaConsoleEncoding {
  try {
    $global:OutputEncoding = [System.Text.Encoding]::UTF8
  }
  catch {
    # A host without $OutputEncoding keeps what it has.
  }
  try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
  }
  catch {
    # A console that cannot change code page keeps the one it has.
  }
}

# Every human-readable line also lands in the open report, when there is one.
function Add-MsoaLogLine {
  param([string]$Text)
  if (-not $script:MsoaReport) { return }
  try {
    Add-Content -LiteralPath $script:MsoaReport -Value $Text -Encoding UTF8
  }
  catch {
    # A report that cannot be written never fails the command it describes.
  }
}

function Write-MsoaLine {
  param([string]$Text = '')
  $line = ConvertTo-MsoaMessage $Text
  Write-MsoaPaint -Text $line
  Add-MsoaLogLine $line
}

function Write-MsoaOk {
  param([string]$Text)
  $line = ConvertTo-MsoaMessage $Text
  Write-MsoaPaint -Text ("  {0} {1}" -f '[ok]', $line) -Colour green
  Add-MsoaLogLine ("  [ok] $line")
}

function Write-MsoaNote {
  param([string]$Text)
  $line = ConvertTo-MsoaMessage $Text
  Write-MsoaPaint -Text ("  {0} {1}" -f '[--]', $line) -Colour dim
  Add-MsoaLogLine ("  [--] $line")
}

function Write-MsoaWarn {
  param([string]$Text)
  $line = ConvertTo-MsoaMessage $Text
  Write-MsoaPaint -Text ("  {0} {1}" -f '[!]', $line) -Colour yellow
  Add-MsoaLogLine ("  [!] $line")
}

function Write-MsoaError {
  param([string]$Text)
  $line = ConvertTo-MsoaMessage $Text
  Write-MsoaPaint -Text ("msoa: {0}" -f $line) -Colour red
  Add-MsoaLogLine ("msoa: $line")
}

# Stop-Msoa — report and exit. Used for usage and precondition failures.
function Stop-Msoa {
  param([string]$Message, [int]$Code = 1)
  $line = ConvertTo-MsoaMessage $Message
  [Console]::Error.WriteLine("msoa: $line")
  Add-MsoaLogLine ("msoa: $line")
  exit $Code
}

function Write-MsoaHeading {
  param([string]$Text)
  $line = ConvertTo-MsoaMessage $Text
  Write-MsoaPaint -Text ''
  Write-MsoaPaint -Text $line -Colour bold
  Add-MsoaLogLine ''
  Add-MsoaLogLine ("== $line ==")
}

function Write-MsoaStep {
  param([string]$Text)
  Write-MsoaPaint -Text ''
  Write-MsoaPaint -Text $Text -Colour blue
  Add-MsoaLogLine ''
  Add-MsoaLogLine $Text
}

function Write-MsoaField {
  param(
    [Parameter(Mandatory = $true)][string]$Name,
    [string]$Value = ''
  )
  Write-MsoaPaint -Text ("  {0,-16} {1}" -f $Name, $Value)
  Add-MsoaLogLine ("  {0}: {1}" -f $Name, $Value)
}

# ---------------------------------------------------------------------------
# version strings
# ---------------------------------------------------------------------------

# Compare-MsoaVersion <a> <b> — -1, 0 or 1. Missing parts count as zero.
function Compare-MsoaVersion {
  param([string]$A = '', [string]$B = '')
  $pa = @()
  $pb = @()
  foreach ($part in ($A -split '[.\-_+]')) { $pa += (Get-MsoaVersionPart $part) }
  foreach ($part in ($B -split '[.\-_+]')) { $pb += (Get-MsoaVersionPart $part) }
  $count = [Math]::Max(4, [Math]::Max($pa.Count, $pb.Count))
  for ($i = 0; $i -lt $count; $i++) {
    $x = 0
    $y = 0
    if ($i -lt $pa.Count) { $x = $pa[$i] }
    if ($i -lt $pb.Count) { $y = $pb[$i] }
    if ($x -gt $y) { return 1 }
    if ($x -lt $y) { return -1 }
  }
  return 0
}

function Get-MsoaVersionPart {
  param([string]$Part)
  if (-not $Part) { return 0 }
  $digits = [regex]::Match($Part, '^[0-9]+')
  if (-not $digits.Success) { return 0 }
  return [int]$digits.Value
}

function Test-MsoaVersionAtLeast {
  param([string]$Value = '', [string]$Minimum = '')
  return ((Compare-MsoaVersion $Value $Minimum) -ge 0)
}

function Get-MsoaVersionMax {
  param([string]$A = '', [string]$B = '')
  if ((Compare-MsoaVersion $A $B) -ge 0) { return $A }
  return $B
}

function Get-MsoaVersionMin {
  param([string]$A = '', [string]$B = '')
  if ((Compare-MsoaVersion $A $B) -le 0) { return $A }
  return $B
}

# ---------------------------------------------------------------------------
# paths and files
# ---------------------------------------------------------------------------

function Resolve-MsoaPath {
  param([Parameter(Mandatory = $true)][string]$Path)
  $expanded = [System.Environment]::ExpandEnvironmentVariables($Path)
  if ($expanded -match '^~') {
    $home_ = $env:USERPROFILE
    if (-not $home_) { $home_ = $env:HOME }
    $expanded = $expanded -replace '^~', $home_
  }
  if ([System.IO.Path]::IsPathRooted($expanded)) {
    return [System.IO.Path]::GetFullPath($expanded)
  }
  return [System.IO.Path]::GetFullPath((Join-Path (Get-Location).Path $expanded))
}

function New-MsoaTempDir {
  $root = $env:TEMP
  if (-not $root) { $root = [System.IO.Path]::GetTempPath() }
  $dir = Join-Path $root ('msoa-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
  New-Item -ItemType Directory -Path $dir -Force | Out-Null
  [void]$script:MsoaCleanupPaths.Add($dir)
  return $dir
}

function Invoke-MsoaCleanup {
  foreach ($path in $script:MsoaCleanupPaths) {
    if ($path -and (Test-Path -LiteralPath $path)) {
      try { Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue }
      catch { }
    }
  }
  $script:MsoaCleanupPaths.Clear()
}

# Copy-MsoaFile — a copy that keeps the original when the copy fails.
function Copy-MsoaFile {
  param([string]$From, [string]$To)
  $dir = Split-Path -Parent $To
  if ($dir -and -not (Test-Path -LiteralPath $dir)) {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
  }
  [System.IO.File]::Copy($From, $To, $true)
}

# Quote-MsoaArg — a Windows command line that survives a space in the path.
function Quote-MsoaArg {
  param([string]$Value)
  if ($Value -match '[\s"]') {
    return '"' + ($Value -replace '"', '\"') + '"'
  }
  return $Value
}

# ---------------------------------------------------------------------------
# JSON
# ---------------------------------------------------------------------------

# Read-MsoaTextFile / Write-MsoaTextFile — text in and out without a BOM.
# Set-Content -Encoding UTF8 writes a byte order mark on Windows PowerShell 5.1,
# and a BOM in front of JSON breaks a reader that does not expect one.
function Read-MsoaTextFile {
  param([Parameter(Mandatory = $true)][string]$Path)
  return [System.IO.File]::ReadAllText($Path)
}

function Write-MsoaTextFile {
  param([Parameter(Mandatory = $true)][string]$Path, [string]$Text = '')
  $parent = Split-Path -Parent $Path
  if ($parent -and -not (Test-Path -LiteralPath $parent)) {
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
  }
  [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

# ---------------------------------------------------------------------------
# preconditions
# ---------------------------------------------------------------------------

function Test-MsoaAllowedUnsupported {
  if ($env:MSOA_ALLOW_UNSUPPORTED -eq '1') { return $true }
  return $false
}

function Assert-MsoaWindows {
  param([string]$What = 'MSoA')
  if ($script:MsoaIsWindows -or (Test-MsoaAllowedUnsupported)) { return }
  Stop-Msoa "$What needs Windows; this host is $([System.Environment]::OSVersion.Platform). (Set MSOA_ALLOW_UNSUPPORTED=1 only for development.)"
}

function Test-MsoaCommand {
  param([string]$Name)
  $cmd = Get-Command -Name $Name -ErrorAction SilentlyContinue
  return [bool]$cmd
}
