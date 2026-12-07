# MSoA for Windows — msoa sysupdate.
#
# On macOS `msoa sysupdate` refreshes the framework compatibility table and
# adapts the framework packs. Windows has no packs to repatch: a translated
# .exe links whatever DLLs are beside it, and the libraries MSoA replaces are
# fetched per app, not kept in a pack. So the only thing this command updates is
# data/win-builds.tsv — the table that turns a build number into a release name
# and a family — and it says so instead of pretending otherwise.
#
# The remote file is validated before anything is written: a table that cannot
# be read is worse than an old one, let alone a truncated one.

$script:MsoaSysUpdateSource = 'https://raw.githubusercontent.com/ciao22king/MSoA/main/data/win-builds.tsv'

# Get-MsoaWinTableSource — the default table URL, on the repository MSOA_REPO
# and the ref MSOA_REF name (main, unless a release pinned something else).
function Get-MsoaWinTableSource {
  return ('https://raw.githubusercontent.com/{0}/{1}/data/win-builds.tsv' -f (Get-MsoaRepoSlug), (Get-MsoaRef))
}

function Test-MsoaWinTableRemote {
  param([string]$Source = '')
  if (-not $Source) { return $false }
  return [bool]($Source -match '^[A-Za-z][A-Za-z0-9+.-]*://')
}

# Test-MsoaWinTableText — the rows and the problems, one problem per line.
# A row is build<TAB>release<TAB>family, with a positive build and a family of
# 10 or 11; `#` starts a comment and blank lines are skipped.
function Test-MsoaWinTableText {
  param([string[]]$Lines = @())

  $rows = New-Object System.Collections.ArrayList
  $problems = New-Object System.Collections.ArrayList
  $number = 0
  foreach ($line in $Lines) {
    $number = $number + 1
    if (-not $line) { continue }
    if ($line.Trim().Length -eq 0) { continue }
    if ($line.TrimStart().StartsWith('#')) { continue }

    $cells = @($line -split "`t")
    if ($cells.Count -ne 3) {
      [void]$problems.Add(('line {0}: expected build, release and family separated by TABs, found {1} column(s)' -f $number, $cells.Count))
      continue
    }
    $build = 0
    $parsed = [int]::TryParse($cells[0].Trim(), [ref]$build)
    if (-not $parsed -or $build -le 0) {
      [void]$problems.Add(('line {0}: build is not a positive number: {1}' -f $number, $cells[0]))
      continue
    }
    $family = $cells[2].Trim()
    if ($family -ne '10' -and $family -ne '11') {
      [void]$problems.Add(('line {0}: family is {1}, expected 10 or 11' -f $number, $family))
      continue
    }
    [void]$rows.Add(@{
        Build   = $build
        Release = $cells[1].Trim()
        Family  = $family
      })
  }
  return @{ Rows = $rows; Problems = $problems }
}

# Read-MsoaWinTableFile — the rows of a table already on disk.
function Read-MsoaWinTableFile {
  param([string]$Path = '')

  $rows = New-Object System.Collections.ArrayList
  if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $rows }
  $lines = @()
  try {
    $lines = @([System.IO.File]::ReadAllLines($Path))
  }
  catch {
    return $rows
  }
  $checked = Test-MsoaWinTableText -Lines $lines
  foreach ($row in $checked.Rows) { [void]$rows.Add($row) }
  return $rows
}

# Get-MsoaWinTableRow — the row for one build number, or $null.
function Get-MsoaWinTableRow {
  param($Rows = @(), [int]$Build = 0)

  foreach ($row in $Rows) {
    if ($row -and [int]$row.Build -eq $Build) { return $row }
  }
  return $null
}

function Format-MsoaWinTableRow {
  param($Row = $null)
  if (-not $Row) { return '' }
  return ('{0} {1} {2}' -f $Row.Build, $Row.Release, $Row.Family)
}

function Invoke-MsoaSysUpdate {
  param([string[]]$Arguments = @())

  $parsed = Get-MsoaParseOptions -Arguments $Arguments -ValueOptions @('--source') -FlagOptions @('--dry-run', '-n', '--force')
  if ($parsed.Positional.Count -gt 0) {
    Stop-Msoa ('sysupdate takes no arguments (got: {0})' -f ($parsed.Positional -join ' '))
  }

  $dryRun = (Test-MsoaOption $parsed.Options '--dry-run') -or (Test-MsoaOption $parsed.Options '-n')
  $force = Test-MsoaOption $parsed.Options '--force'
  $source = Get-MsoaOption $parsed.Options '--source'
  if (-not $source) { $source = Get-MsoaWinTableSource }
  $table = Join-Path $script:MsoaDataDir 'win-builds.tsv'
  $backup = $table + '.msoa-orig'

  Write-MsoaHeading 'MSoA sysupdate'
  Write-MsoaField 'host' (Get-MsoaHostDescription)
  Write-MsoaField 'source' $source
  Write-MsoaField 'table' $table

  # Reading the new table. A local file is used as it is, which is what makes
  # --source testable and what a mirror checked out by hand looks like.
  $remoteText = ''
  if (Test-MsoaWinTableRemote $source) {
    if (Test-MsoaNetOffline) {
      Write-MsoaWarn 'offline mode (MSOA_OFFLINE=1): cannot download the table, so nothing was changed'
      Write-MsoaNote ('the table in use is still {0}' -f $table)
      return 1
    }
    $download = Join-Path (New-MsoaTempDir) 'win-builds.tsv'
    if (-not (Get-MsoaNetFetch -Uri $source -OutFile $download)) {
      Write-MsoaWarn ('could not download {0}: {1}' -f $source, $script:NET_Error)
      Write-MsoaNote 'the table on disk was not touched'
      return 1
    }
    $remoteText = Read-MsoaTextFile -Path $download
  }
  else {
    $path = Resolve-MsoaPath $source
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
      Write-MsoaWarn ('no such file: {0}' -f $path)
      Write-MsoaNote 'the table on disk was not touched'
      return 1
    }
    $remoteText = Read-MsoaTextFile -Path $path
  }

  $remoteLines = @($remoteText -split "`r?`n")
  $checked = Test-MsoaWinTableText -Lines $remoteLines
  if ($checked.Problems.Count -gt 0) {
    foreach ($problem in $checked.Problems) { Write-MsoaLine ('  {0}' -f $problem) }
    Write-MsoaWarn ('the new table does not parse ({0} problem(s)); {1} was not touched' -f $checked.Problems.Count, $table)
    return 1
  }
  $remoteRows = @($checked.Rows)
  if ($remoteRows.Count -eq 0) {
    Write-MsoaWarn ('the new table has no build row in it; {0} was not touched' -f $table)
    return 1
  }

  $localRows = @(Read-MsoaWinTableFile -Path $table)
  Write-MsoaField 'rows before' $localRows.Count
  Write-MsoaField 'rows after' $remoteRows.Count

  $added = @()
  $changed = @()
  foreach ($row in $remoteRows) {
    $old = Get-MsoaWinTableRow -Rows $localRows -Build ([int]$row.Build)
    if (-not $old) {
      $added += $row
      continue
    }
    if ([string]$old.Release -ne [string]$row.Release -or [string]$old.Family -ne [string]$row.Family) {
      $changed += @{ Row = $row; Old = $old }
    }
  }
  $removed = @()
  foreach ($row in $localRows) {
    if (-not (Get-MsoaWinTableRow -Rows $remoteRows -Build ([int]$row.Build))) { $removed += $row }
  }

  if ($added.Count -eq 0 -and $removed.Count -eq 0 -and $changed.Count -eq 0) {
    Write-MsoaOk ('no changes: the table already matches {0}' -f $source)
  }
  else {
    Write-MsoaStep 'changes'
    foreach ($row in $added) { Write-MsoaLine ('  + {0}' -f (Format-MsoaWinTableRow $row)) }
    foreach ($row in $removed) { Write-MsoaLine ('  - {0}' -f (Format-MsoaWinTableRow $row)) }
    foreach ($entry in $changed) {
      $before = ('{0} {1}' -f $entry.Old.Release, $entry.Old.Family)
      $after = ('{0} {1}' -f $entry.Row.Release, $entry.Row.Family)
      Write-MsoaLine ('  ~ {0}: {1} -> {2}' -f $entry.Row.Build, $before, $after)
    }
  }

  if ($remoteRows.Count -lt $localRows.Count -and -not $force) {
    Write-MsoaWarn ('refusing to shrink the table from {0} to {1} rows without --force' -f $localRows.Count, $remoteRows.Count)
    Write-MsoaNote 'the table on disk was not touched'
    return 1
  }

  if ($dryRun) {
    Write-MsoaNote ('dry run: {0} would be replaced, and {1} kept as the backup' -f $table, $backup)
    Write-MsoaNote 'dry run: nothing was written'
    Write-MsoaNote 'on Windows there is no framework pack to repatch: sysupdate refreshes the build table only'
    return 0
  }

  # The backup is the table as it was before the first update ever, so a second
  # run does not overwrite it with an already updated one.
  if ((Test-Path -LiteralPath $table -PathType Leaf) -and -not (Test-Path -LiteralPath $backup -PathType Leaf)) {
    Copy-MsoaFile -From $table -To $backup
    Write-MsoaOk ('backup: {0}' -f $backup)
  }
  elseif (Test-Path -LiteralPath $backup -PathType Leaf) {
    Write-MsoaNote ('backup kept: {0}' -f $backup)
  }
  else {
    Write-MsoaNote ('there was no table to back up: {0}' -f $table)
  }

  $normalized = (($remoteText -replace "`r`n", "`n") -replace "`r", "`n")
  if (-not $normalized.EndsWith("`n")) { $normalized = $normalized + "`n" }
  $normalized = $normalized -replace "`n", "`r`n"
  try {
    Write-MsoaTextFile -Path $table -Text $normalized
  }
  catch {
    Write-MsoaWarn ('could not write {0}: {1}' -f $table, $_.Exception.Message)
    return 1
  }
  Write-MsoaOk ('the build table is now {0} row(s)' -f $remoteRows.Count)

  Write-MsoaNote 'on Windows there is no framework pack to repatch: sysupdate refreshes the build table only'
  Write-MsoaNote 'nothing else on this PC was changed (no registry, no installed app, no DLL)'
  return 0
}
