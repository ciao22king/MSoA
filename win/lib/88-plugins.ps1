# MSoA for Windows — third-party steps.
#
# A plugin is a line in a configuration file, not a change to MSoA's scripts:
#
#   name<TAB>stage<TAB>command
#
# The file is %APPDATA%\MSoA\plugins.tsv (or the file $env:MSOA_PLUGIN_FILE
# names), and `#` starts a comment. One stage exists today:
#
#   post-translate   runs on the translated copy as soon as it has been written,
#                    before the launcher, the record and the registration, so a
#                    plugin can change the payload and what MSoA writes about
#                    the copy still describes what it actually shipped
#
# The command runs through `cmd.exe /c` with the working directory set to the
# parent of the translated copy, and these variables in the environment:
#
#   MSOA_PLUGIN_NAME    the name from the first column
#   MSOA_PLUGIN_STAGE   post-translate
#   MSOA_PLUGIN_APP     the translated folder (the package folder for an MSIX)
#   MSOA_PLUGIN_INPUT   the input the user gave
#   MSOA_PLUGIN_ROOT    MSoA's own directory, for a plugin that wants its data
#
# A plugin that fails, or runs longer than $env:MSOA_PLUGIN_TIMEOUT seconds (60
# by default), is reported and nothing more: the translation is already on disk
# at that point, and a third-party step that breaks must not take the app down
# with it.
#
# On a host that is not Windows — the test suite runs on Linux — cmd.exe does
# not exist, so the same line is handed to `sh` instead. Nothing else changes;
# the Windows path is the one that ships.

$script:MsoaPluginStages = @('post-translate')
$script:MsoaPluginTimeoutDefault = 60

# ---------------------------------------------------------------------------
# the file
# ---------------------------------------------------------------------------

function Get-MsoaPluginFile {
  $value = $env:MSOA_PLUGIN_FILE
  if ($value) { return (Resolve-MsoaPath $value) }
  if ($env:APPDATA) {
    return (Join-Path (Join-Path $env:APPDATA 'MSoA') 'plugins.tsv')
  }
  return (Join-Path $script:MsoaStateDir 'plugins.tsv')
}

function Get-MsoaPluginTimeout {
  $text = $env:MSOA_PLUGIN_TIMEOUT
  if (-not $text) { return $script:MsoaPluginTimeoutDefault }
  $text = $text.Trim()
  if ($text -notmatch '^[0-9]+$') { return $script:MsoaPluginTimeoutDefault }
  if ($text.Length -gt 6) { return 86400 }
  $seconds = [int]$text
  if ($seconds -le 0) { return $script:MsoaPluginTimeoutDefault }
  if ($seconds -gt 86400) { return 86400 }
  return $seconds
}

# Read-MsoaPluginRecords — the file's lines that carry a plugin, with the
# 1-based line number they have in the file, so a problem can always be found.
function Read-MsoaPluginRecords {
  param([string]$File)

  $records = @()
  if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return $records }
  $lines = @()
  try {
    $lines = @([System.IO.File]::ReadAllLines($File))
  }
  catch {
    return $records
  }
  for ($i = 0; $i -lt $lines.Count; $i++) {
    $line = $lines[$i]
    if (-not $line) { continue }
    if ($line.Trim().Length -eq 0) { continue }
    if ($line.TrimStart().StartsWith('#')) { continue }
    $records += @{ Line = ($i + 1); Text = $line }
  }
  return $records
}

function New-MsoaPluginEntry {
  param([int]$Line = 0, [string]$Name = '', [string]$Stage = '', [string]$Command = '')
  return @{ Line = $Line; Name = $Name; Stage = $Stage; Command = $Command }
}

# Split-MsoaPluginLine — name, stage and command from one file line, or $null
# when the line has fewer than two tabs. The command is the rest of the line:
# the macOS CLI reads with `IFS=$tab read -r name stage command`, so a tab
# inside the command is part of the command, not a fourth field. Splitting on
# every tab (the old code) hid such a plugin from the list, rejected it in
# `plugins check`, and still ran it — three parsers, three answers.
function Split-MsoaPluginLine {
  param([string]$Text)

  $first = $Text.IndexOf("`t")
  if ($first -lt 0) { return $null }
  $second = $Text.IndexOf("`t", $first + 1)
  if ($second -lt 0) { return $null }
  return @(
    $Text.Substring(0, $first)
    $Text.Substring($first + 1, $second - $first - 1)
    $Text.Substring($second + 1)
  )
}

# Get-MsoaPluginEntries — every well-formed line, in the order the file lists
# them. The lister and the runner share this parser, so `msoa plugins` can never
# show a step that would not run, or hide one that would.
function Get-MsoaPluginEntries {
  param([string]$File)

  $entries = @()
  foreach ($record in (Read-MsoaPluginRecords -File $File)) {
    $fields = Split-MsoaPluginLine -Text $record.Text
    if ($null -eq $fields) { continue }
    $entries += (New-MsoaPluginEntry -Line $record.Line -Name $fields[0] -Stage $fields[1] -Command $fields[2])
  }
  return $entries
}

# Get-MsoaPluginProblems — one string per problem, each naming its line.
function Get-MsoaPluginProblems {
  param([string]$File)

  $problems = @()
  foreach ($record in (Read-MsoaPluginRecords -File $File)) {
    $fields = Split-MsoaPluginLine -Text $record.Text
    if ($null -eq $fields) {
      $problems += ('{0}:{1}: expected name, stage and command separated by TABs' -f $File, $record.Line)
      continue
    }
    $name = $fields[0]
    $stage = $fields[1]
    $command = $fields[2]
    if (-not $name) {
      $problems += ('{0}:{1}: the name is empty' -f $File, $record.Line)
    }
    if ($script:MsoaPluginStages -notcontains $stage) {
      $problems += ('{0}:{1}: unknown stage: {2} ({3})' -f $File, $record.Line, $stage, ($script:MsoaPluginStages -join ', '))
    }
    if (-not $command) {
      if ($name) { $problems += ('{0}:{1}: {2} has no command' -f $File, $record.Line, $name) }
      else { $problems += ('{0}:{1}: the command is empty' -f $File, $record.Line) }
    }
  }
  return $problems
}

# ---------------------------------------------------------------------------
# the runner
# ---------------------------------------------------------------------------

function ConvertTo-MsoaShellQuote {
  param([string]$Value)
  return "'" + ($Value -replace "'", "'\''") + "'"
}

# Get-MsoaPluginTail — the last readable lines of a captured stream.
function Get-MsoaPluginTail {
  param([string]$Path, [int]$Count = 3)

  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
  $lines = @()
  try {
    $lines = @([System.IO.File]::ReadAllLines($Path))
  }
  catch {
    return @()
  }
  $start = $lines.Count - $Count
  if ($start -lt 0) { $start = 0 }
  $tail = @()
  for ($i = $start; $i -lt $lines.Count; $i++) {
    $text = $lines[$i].Trim()
    if ($text) { $tail += $text }
  }
  return $tail
}

function New-MsoaPluginResult {
  param([int]$Code = 0, [string[]]$Lines = @())
  return @{ Code = $Code; Lines = @($Lines) }
}

# Invoke-MsoaPluginCommand — the plugin's own line, run once.
# 0 when it succeeded, its exit status otherwise, 124 on timeout.
function Invoke-MsoaPluginCommand {
  param($Entry, [string]$App, [string]$InputValue, [int]$Timeout)

  $parent = Split-Path -Parent $App
  if (-not $parent) { $parent = (Get-Location).Path }

  # The two streams are read while the plugin runs, not collected into files by
  # the shell: a redirection added to the plugin's own line overrides the one the
  # plugin wrote itself (that is how `echo ok>"%MSOA_PLUGIN_APP%\plugin.txt"`
  # stopped producing its file), and the kernel buffers the pipe, which the reads
  # below drain, so nothing can deadlock.
  $scratch = New-MsoaTempDir
  $outFile = Join-Path $scratch 'plugin.out'
  $errFile = Join-Path $scratch 'plugin.err'

  $info = New-Object System.Diagnostics.ProcessStartInfo
  $info.UseShellExecute = $false
  $info.CreateNoWindow = $true
  $info.WorkingDirectory = $parent
  $info.RedirectStandardOutput = $true
  $info.RedirectStandardError = $true
  if ($script:MsoaIsWindows) {
    # The line goes into a .cmd of its own, as it goes into a .sh below. cmd.exe
    # /c on the line itself cannot carry a plugin that already has quotes in it:
    # cmd strips the outer pair it is given, which leaves the plugin's own
    # redirection unterminated ("The filename, directory name, or volume label
    # syntax is incorrect.").
    $scriptPath = Join-Path $scratch 'plugin.cmd'
    Write-MsoaTextFile -Path $scriptPath -Text ($Entry.Command + "`r`n")
    $info.FileName = 'cmd.exe'
    $info.Arguments = '/c ""' + $scriptPath + '""'
  }
  else {
    # A host without cmd.exe: the same line, given to sh.
    $scriptPath = Join-Path $scratch 'plugin.sh'
    Write-MsoaTextFile -Path $scriptPath -Text ($Entry.Command + "`n")
    $info.FileName = 'sh'
    $info.Arguments = '"' + $scriptPath + '"'
  }

  $names = @('MSOA_PLUGIN_NAME', 'MSOA_PLUGIN_STAGE', 'MSOA_PLUGIN_APP', 'MSOA_PLUGIN_INPUT', 'MSOA_PLUGIN_ROOT')
  $values = @($Entry.Name, $Entry.Stage, $App, $InputValue, $script:MsoaRoot)
  $previous = @{}
  for ($i = 0; $i -lt $names.Count; $i++) {
    $previous[$names[$i]] = [Environment]::GetEnvironmentVariable($names[$i])
    [Environment]::SetEnvironmentVariable($names[$i], $values[$i])
  }

  $process = New-Object System.Diagnostics.Process
  try {
    $process.StartInfo = $info
    [void]$process.Start()
  }
  catch {
    return (New-MsoaPluginResult -Code 127 -Lines @(('could not start it: {0}' -f $_.Exception.Message)))
  }
  finally {
    # The child has its own copy of the environment by now.
    foreach ($name in $names) {
      [Environment]::SetEnvironmentVariable($name, $previous[$name])
    }
  }

  $outRead = $process.StandardOutput.ReadToEndAsync()
  $errRead = $process.StandardError.ReadToEndAsync()

  $finished = $process.WaitForExit($Timeout * 1000)
  $code = 124
  if ($finished) {
    $code = $process.ExitCode
  }
  else {
    try { $process.Kill() } catch { }
    try { [void]$process.WaitForExit(5000) } catch { }
  }

  # What the plugin printed, kept in the two files the tail below reads. Bounded:
  # a child the kill left running may still hold the pipe open.
  foreach ($pair in @(@($outFile, $outRead), @($errFile, $errRead))) {
    $captured = ''
    try {
      if ($pair[1].Wait(2000)) { $captured = [string]$pair[1].Result }
    }
    catch {
      $captured = ''
    }
    try { Write-MsoaTextFile -Path $pair[0] -Text $captured } catch { }
  }

  $lines = @()
  if ($code -ne 0) {
    $lines = @(Get-MsoaPluginTail -Path $errFile) + @(Get-MsoaPluginTail -Path $outFile)
  }
  return (New-MsoaPluginResult -Code $code -Lines $lines)
}

# Invoke-MsoaPluginStage <stage> <app> <input> — every plugin for that stage, in
# the order the file lists them. Never fails the translation: a broken plugin is
# a warning on work that has already been written.
function Invoke-MsoaPluginStage {
  param([string]$Stage, [string]$App, [string]$InputValue)

  $file = Get-MsoaPluginFile
  if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return 0 }

  $entries = @()
  foreach ($entry in (Get-MsoaPluginEntries -File $file)) {
    if ($entry.Stage -eq $Stage) { $entries += $entry }
  }
  if ($entries.Count -eq 0) { return 0 }

  $timeout = Get-MsoaPluginTimeout
  Write-MsoaStep ('plugins: {0}' -f $Stage)
  foreach ($entry in $entries) {
    Write-MsoaNote ('plugin {0}' -f $entry.Name)
    $result = Invoke-MsoaPluginCommand -Entry $entry -App $App -InputValue $InputValue -Timeout $timeout
    if ($result.Code -eq 0) {
      Write-MsoaOk ('plugin {0} finished' -f $entry.Name)
      continue
    }
    if ($result.Code -eq 124) {
      Write-MsoaWarn ('plugin {0} timed out after {1}s; the translation still stands' -f $entry.Name, $timeout)
    }
    else {
      Write-MsoaWarn ('plugin {0} failed (exit {1}); the translation still stands' -f $entry.Name, $result.Code)
    }
    foreach ($line in $result.Lines) {
      Write-MsoaNote ('{0}: {1}' -f $entry.Name, $line)
    }
  }
  return $entries.Count
}

# ---------------------------------------------------------------------------
# the command
# ---------------------------------------------------------------------------

function Invoke-MsoaPlugins {
  param([string[]]$Arguments = @())

  $parsed = Get-MsoaParseOptions -Arguments $Arguments -FlagOptions @()
  $sub = 'list'
  if ($parsed.Positional.Count -gt 0) { $sub = $parsed.Positional[0] }
  if ($parsed.Positional.Count -gt 1) { Stop-Msoa 'usage: msoa plugins [list|check]' }

  $file = Get-MsoaPluginFile
  switch ($sub) {
    'list' {
      Write-MsoaHeading 'MSoA plugins'
      Write-MsoaField 'file' $file
      if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        Write-MsoaNote 'no plugin file: nothing runs after a translation'
        Write-MsoaLine '  Add one line per step:  name<TAB>post-translate<TAB>command'
        return 0
      }
      $shown = 0
      foreach ($entry in (Get-MsoaPluginEntries -File $file)) {
        if ($script:MsoaPluginStages -notcontains $entry.Stage) { continue }
        Write-MsoaLine ('  {0,-15} {1}  {2}' -f $entry.Stage, $entry.Name, $entry.Command)
        $shown++
      }
      if ($shown -eq 0) {
        Write-MsoaNote 'no plugin registered for post-translate'
      }
      return 0
    }
    'check' {
      if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        Write-MsoaLine ('  {0}: no such file' -f $file)
        Write-MsoaNote 'nothing would run; create it with: name<TAB>post-translate<TAB>command'
        return 1
      }
      $problems = @(Get-MsoaPluginProblems -File $file)
      foreach ($problem in $problems) {
        Write-MsoaLine ('  {0}' -f $problem)
      }
      if ($problems.Count -gt 0) {
        Write-MsoaWarn ('{0} problem(s) in {1}' -f $problems.Count, $file)
        return 1
      }
      Write-MsoaOk ('{0} parses' -f $file)
      return 0
    }
    default {
      Stop-Msoa 'usage: msoa plugins [list|check]'
    }
  }
}
