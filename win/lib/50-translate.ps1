# MSoA for Windows — translate, install, run, revert, history.
#
# `translate` produces a copy that Windows will accept, and says exactly what it
# changed. There are three things it can change, and no others:
#
#   * the MSIX gate: TargetDeviceFamily MinVersion in AppxManifest.xml, which is
#     what makes Windows refuse to install a package built for a newer release
#   * the manifest of an .exe: maxversiontested, and requestedExecutionLevel when
#     --as-invoker is asked for
#   * the PE header: the OS and subsystem versions the file advertises
#
# It never claims to add an API the running Windows does not have. When an app
# decides at runtime, the compatibility layer is the answer, and the launcher
# `translate` writes is what applies it.

# ---------------------------------------------------------------------------
# reports
# ---------------------------------------------------------------------------

function Start-MsoaReport {
  param([string]$Label = '')

  $script:MsoaReport = ''
  $script:MsoaLastReport = ''
  $dir = Join-Path $script:MsoaStateDir 'reports'
  try {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
  }
  catch {
    return
  }

  # One report per translation, never one per second: two translations that land
  # in the same second (a suite of small apps, a script looping) would otherwise
  # write the same file name and the second would bury the first, which is how a
  # name that matches two translations came to match one.
  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $path = Join-Path $dir ('{0}.log' -f $stamp)
  $suffix = 2
  while (Test-Path -LiteralPath $path) {
    $path = Join-Path $dir ('{0}-{1}.log' -f $stamp, $suffix)
    $suffix++
  }
  $lines = @(
    ('MSoA {0}' -f $script:MsoaVersion),
    ('date   : {0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')),
    ('host   : {0}' -f (Get-MsoaHostDescription)),
    ('input  : {0}' -f $Label),
    ('--------------------------------')
  )
  try {
    Set-Content -LiteralPath $path -Value $lines -Encoding UTF8
    $script:MsoaReport = $path
  }
  catch {
    $script:MsoaReport = ''
  }
}

# Set-MsoaReportOrigin — the one line `msoa update` looks for: where this
# package came from. Written at the start of the line, so it can be read back
# without disturbing the `input` and `result` lines history parses.
function Set-MsoaReportOrigin {
  param([string]$Value = '')
  if (-not $script:MsoaReport -or -not $Value) { return }
  try {
    Add-Content -LiteralPath $script:MsoaReport -Value ('origin: ' + $Value) -Encoding UTF8
  }
  catch {
    # The report is a convenience, never a reason to fail.
  }
}

function Complete-MsoaReport {
  param([string]$Result = 'unknown')
  if (-not $script:MsoaReport) { return }
  try {
    Add-Content -LiteralPath $script:MsoaReport -Value @(
      '--------------------------------',
      ('result : {0}' -f $Result)
    ) -Encoding UTF8
    $script:MsoaLastReport = $script:MsoaReport
    Remove-MsoaOldReports
  }
  catch {
    # The report is a convenience, never a reason to fail.
  }
}

function Remove-MsoaOldReports {
  $dir = Join-Path $script:MsoaStateDir 'reports'
  if (-not (Test-Path -LiteralPath $dir)) { return }
  $reports = @(Get-ChildItem -LiteralPath $dir -Filter '*.log' -ErrorAction SilentlyContinue | Sort-Object -Property LastWriteTime -Descending)
  if ($reports.Count -le $script:MsoaMaxReports) { return }
  for ($i = $script:MsoaMaxReports; $i -lt $reports.Count; $i++) {
    try { Remove-Item -LiteralPath $reports[$i].FullName -Force -ErrorAction SilentlyContinue }
    catch { }
  }
}

function Invoke-MsoaHistory {
  param([string[]]$Arguments = @())
  Write-MsoaHeading 'MSoA history'
  $dir = Join-Path $script:MsoaStateDir 'reports'
  if (-not (Test-Path -LiteralPath $dir)) {
    Write-MsoaLine '  no translations recorded yet'
    return 0
  }
  $reports = @(Get-ChildItem -LiteralPath $dir -Filter '*.log' -ErrorAction SilentlyContinue |
      Sort-Object -Property LastWriteTime -Descending | Select-Object -First 20)
  if ($reports.Count -eq 0) {
    Write-MsoaLine '  no translations recorded yet'
    return 0
  }
  foreach ($report in $reports) {
    $result = 'incomplete'
    $input = ''
    foreach ($line in (Get-Content -LiteralPath $report.FullName -ErrorAction SilentlyContinue)) {
      if ($line -match '^result\s*:\s*(.+)$') { $result = $Matches[1].Trim() }
      if ($line -match '^input\s*:\s*(.+)$') { $input = $Matches[1].Trim() }
    }
    Write-MsoaLine ('  {0,-20} {1,-12} {2}' -f $report.BaseName, $result, $input)
  }
  Write-MsoaLine ''
  Write-MsoaLine ('  reports live in: {0}' -f $dir)
  return 0
}

# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

# Get-MsoaOsVersionForBuild — the version string a build is known by, which is
# what the PE header records.
function Get-MsoaOsVersionForBuild {
  param([int]$Build = 0)
  if ($Build -ge 10240) { return '10.0' }
  if ($Build -ge 9600) { return '6.3' }
  if ($Build -ge 9200) { return '6.2' }
  if ($Build -ge 7600) { return '6.1' }
  if ($Build -ge 6000) { return '6.0' }
  if ($Build -ge 2600) { return '5.1' }
  return '10.0'
}

# Get-MsoaParseOptions — the flat option parser the commands share.
function Get-MsoaParseOptions {
  param(
    [string[]]$Arguments = @(),
    [string[]]$ValueOptions = @(),
    [string[]]$FlagOptions = @()
  )
  $result = @{ Options = @{}; Positional = @(); Extra = @() }
  for ($i = 0; $i -lt $Arguments.Count; $i++) {
    $argument = $Arguments[$i]
    if ($argument -eq '--') {
      $rest = @()
      for ($j = $i + 1; $j -lt $Arguments.Count; $j++) { $rest += $Arguments[$j] }
      $result.Extra = $rest
      break
    }
    if ($argument -match '^-') {
      $name = $argument
      $value = $null
      if ($argument -match '^--?([A-Za-z0-9-]+)=(.*)$') {
        $name = '-' + $Matches[1]
        $value = $Matches[2]
      }
      $known = $false
      foreach ($candidate in $ValueOptions) {
        if ($name -ieq $candidate) {
          if ($null -eq $value) {
            $i++
            if ($i -ge $Arguments.Count) { Stop-Msoa ("{0} needs a value" -f $name) }
            $value = $Arguments[$i]
          }
          $result.Options[$candidate] = $value
          $known = $true
          break
        }
      }
      if ($known) { continue }
      foreach ($candidate in $FlagOptions) {
        if ($name -ieq $candidate) {
          $result.Options[$candidate] = $true
          $known = $true
          break
        }
      }
      if ($known) { continue }
      Stop-Msoa ("unknown option: {0} (see: msoa help)" -f $argument)
    }
    $result.Positional = @($result.Positional + $argument)
  }
  return $result
}

function Test-MsoaOption {
  param($Options, [string]$Name)
  if (-not $Options) { return $false }
  return $Options.Contains($Name)
}

function Get-MsoaOption {
  param($Options, [string]$Name, [string]$Default = '')
  if (-not $Options) { return $Default }
  if ($Options.Contains($Name)) { return [string]$Options[$Name] }
  return $Default
}

# ---------------------------------------------------------------------------
# translate
# ---------------------------------------------------------------------------

function Invoke-MsoaTranslate {
  param([string[]]$Arguments = @())

  $parsed = Get-MsoaParseOptions -Arguments $Arguments -ValueOptions @(
    '--target', '-t', '--output', '-o', '--layer', '--manifest-os', '--repo', '--url'
  ) -FlagOptions @(
    '--as-invoker', '--no-pe', '--replace', '--force', '-f', '--dry-run', '-n',
    '--strict', '--no-pack', '--fetch', '--no-fetch', '--shim'
  )
  if ($parsed.Positional.Count -eq 0) {
    Stop-Msoa 'usage: msoa translate <app.exe|package.msix> [options]'
  }
  if ($parsed.Positional.Count -gt 1) {
    Stop-Msoa 'translate takes one input at a time'
  }
  $input = $parsed.Positional[0]
  Assert-MsoaWindows 'msoa translate'

  $options = $parsed.Options
  $dryRun = Test-MsoaOption $options '--dry-run'
  $force = (Test-MsoaOption $options '--force') -or (Test-MsoaOption $options '-f')
  $strict = Test-MsoaOption $options '--strict'

  $targetBuild = Get-MsoaHostBuild
  $targetOption = Get-MsoaOption $options '--target'
  if (-not $targetOption) { $targetOption = Get-MsoaOption $options '-t' }
  if ($targetOption) {
    $targetBuild = ConvertTo-MsoaBuild $targetOption
    if ($targetBuild -le 0) { Stop-Msoa ("--target needs a Windows build number or version, not {0}" -f $targetOption) }
    if ($targetBuild -lt 2600) {
      Stop-Msoa ('--target {0} is older than Windows XP (build 2600), the oldest Windows MSoA names' -f $targetBuild)
    }
  }

  $outputRoot = Get-MsoaOption $options '--output'
  if (-not $outputRoot) { $outputRoot = Get-MsoaOption $options '-o' }
  if (-not $outputRoot) { $outputRoot = $script:MsoaDefaultOutput }
  $outputRoot = Resolve-MsoaPath $outputRoot

  if (-not $dryRun) {
    Start-MsoaReport $input
  }

  # Where this package came from, if the user said. Nothing is downloaded or
  # looked up: it is a note in the report, so a later `msoa update` can find it.
  $originValue = ''
  $originRepo = Get-MsoaOption $options '--repo'
  $originUrl = Get-MsoaOption $options '--url'
  if ($originRepo) { $originValue = 'repo ' + $originRepo }
  elseif ($originUrl) { $originValue = 'url ' + $originUrl }
  if ($originValue) {
    Write-MsoaPaint -Text ('  {0,-16} {1}' -f 'origin', $originValue)
    if (-not $dryRun) { Set-MsoaReportOrigin -Value $originValue }
  }

  [void](Invoke-MsoaAnalyze $input)
  $an = Get-MsoaAnalysis
  if ($an.Error) {
    Stop-Msoa ("cannot translate {0}: {1}" -f $input, $an.Error)
  }
  if ($an.Kind -eq 'msix' -and $targetBuild -lt 10240) {
    Stop-Msoa ('--target {0} is below Windows 10 (build 10240), where MSIX starts' -f $targetBuild)
  }

  if ($an.Kind -eq 'msix' -and (Test-MsoaOption $options '--shim')) {
    Write-MsoaNote '--shim applies to .exe files: a package has no folder beside it to write a stub in'
  }

  try {
    if ($an.Kind -eq 'msix') {
      $code = Invoke-MsoaTranslateMsix -Analysis $an -OutputRoot $outputRoot -TargetBuild $targetBuild `
        -DryRun:$dryRun -Force:$force -Strict:$strict -NoPack:(Test-MsoaOption $options '--no-pack') `
        -PluginInput $input
    }
    else {
      $code = Invoke-MsoaTranslateExe -Analysis $an -OutputRoot $outputRoot -TargetBuild $targetBuild `
        -DryRun:$dryRun -Force:$force -Strict:$strict -NoPe:(Test-MsoaOption $options '--no-pe') `
        -AsInvoker:(Test-MsoaOption $options '--as-invoker') `
        -ManifestOs:(Get-MsoaOption $options '--manifest-os') `
        -Layer:(Get-MsoaOption $options '--layer') `
        -NoFetch:(Test-MsoaOption $options '--no-fetch') `
        -Shim:(Test-MsoaOption $options '--shim') `
        -Replace:(Test-MsoaOption $options '--replace') `
        -PluginInput $input
    }
  }
  catch {
    if (-not $dryRun) { Complete-MsoaReport 'failed' }
    Stop-Msoa $_.Exception.Message
  }

  if (-not $dryRun) {
    if ($code -eq 0) { Complete-MsoaReport 'translated' } else { Complete-MsoaReport 'failed' }
  }
  return $code
}

function Invoke-MsoaTranslateExe {
  param(
    $Analysis,
    [string]$OutputRoot,
    [int]$TargetBuild,
    [switch]$DryRun,
    [switch]$Force,
    [switch]$Strict,
    [switch]$NoPe,
    [switch]$AsInvoker,
    [string]$ManifestOs = '',
    [string]$Layer = '',
    [switch]$NoFetch,
    [switch]$Shim,
    [switch]$Replace,
    [string]$PluginInput = ''
  )

  $source = $Analysis.Path
  $base = [System.IO.Path]::GetFileNameWithoutExtension($source)
  $targetDir = Join-Path $OutputRoot $base
  $targetExe = Join-Path $targetDir ([System.IO.Path]::GetFileName($source))
  $backup = Join-Path $targetDir ($base + '.msoa-orig')
  $metadata = Join-Path $targetDir ($base + '.msoa.json')
  $launcher = Join-Path $targetDir ($base + '.msoa.cmd')

  Write-MsoaHeading 'MSoA translate'
  Write-MsoaField 'host' (Get-MsoaHostDescription)
  Write-MsoaField 'input' $source
  Write-MsoaField 'output' $targetExe
  Write-MsoaField 'target build' (Get-MsoaBuildLabel $TargetBuild)

  if ($Analysis.IsSigned) {
    Write-MsoaNote 'the original is Authenticode-signed; the copy is not, because patching any byte invalidates the signature'
  }

  $layerNames = @()
  if ($Layer) {
    if ($Layer -ieq 'auto') {
      $recommended = Get-MsoaLayerSuggestion
      if ($recommended) { $layerNames = @($recommended) }
    }
    else {
      $layerNames = @($Layer -split '[,\s]+' | Where-Object { $_ })
    }
    foreach ($name in $layerNames) {
      if (-not (Test-MsoaLayerName $name)) {
        Add-MsoaAdvisory ("the layer {0} is not one MSoA knows; Windows only applies the ones it ships" -f $name)
      }
    }
  }

  $plan = New-Object System.Collections.ArrayList
  if (-not $NoPe) {
    [void]$plan.Add(('PE header: OS version {0} -> {1}, subsystem {2} -> at most {1}' -f $Analysis.Pe.OsVersion, (Get-MsoaOsVersionForBuild $TargetBuild), $Analysis.Pe.SubsystemVersion))
  }
  if ($AsInvoker) {
    if ($Analysis.Manifest -and $Analysis.Manifest.ExecutionLevel -match 'requireAdministrator|highestAvailable') {
      [void]$plan.Add(('manifest: requestedExecutionLevel {0} -> asInvoker' -f $Analysis.Manifest.ExecutionLevel))
    }
    else {
      [void]$plan.Add('manifest: requestedExecutionLevel already runs as the current user')
    }
  }
  if ($Analysis.Manifest -and $Analysis.Manifest.MaxVersionTested) {
    [void]$plan.Add(('manifest: maxversiontested {0} -> 10.0.{1}.0' -f $Analysis.Manifest.MaxVersionTested, $TargetBuild))
  }
  if ($ManifestOs) {
    [void]$plan.Add(('manifest: supportedOS -> {0}' -f $ManifestOs))
  }
  if ($layerNames.Count -gt 0) {
    [void]$plan.Add(('compatibility layer: {0}' -f ($layerNames -join ' ')))
  }
  [void]$plan.Add(('launcher: {0}' -f [System.IO.Path]::GetFileName($launcher)))

  Write-MsoaStep 'plan'
  foreach ($step in $plan) { Write-MsoaLine ('  - {0}' -f $step) }

  if ($DryRun) {
    Write-MsoaNote 'dry run: nothing was written'
    return 0
  }

  if ((Test-Path -LiteralPath $targetDir) -and -not $Force) {
    Stop-Msoa ("{0} already exists (use --force to replace it)" -f $targetDir)
  }

  New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
  Copy-MsoaFile -From $source -To $targetExe
  Copy-MsoaFile -From $source -To $backup

  # A sidecar manifest travels with the executable.
  $sidecar = $source + '.manifest'
  if ($Analysis.ManifestSource -eq 'sidecar' -and (Test-Path -LiteralPath $sidecar -PathType Leaf)) {
    Copy-MsoaFile -From $sidecar -To ($targetExe + '.manifest')
  }

  $changes = New-Object System.Collections.ArrayList

  if (-not $NoPe) {
    $newOs = Get-MsoaOsVersionForBuild $TargetBuild
    $newSubsystem = Get-MsoaVersionMin $Analysis.Pe.SubsystemVersion $newOs
    $patch = Set-MsoaPeHeader -Path $targetExe -OsVersion $newOs -SubsystemVersion $newSubsystem
    if ($patch.Changed) {
      [void]$changes.Add(('PE header {0} -> {1}' -f $patch.Before.OsVersion, $patch.After.OsVersion))
    }
    else {
      [void]$changes.Add('PE header left alone (already at the target)')
    }
    Write-MsoaOk ('header: {0}' -f (($changes | Select-Object -Last 1)))
  }

  if ($Analysis.ManifestXml) {
    $updated = Update-MsoaManifest -Xml $Analysis.ManifestXml -TargetBuild $TargetBuild `
      -AsInvoker:$AsInvoker -ManifestOs $ManifestOs
    foreach ($change in $updated.Changes) {
      if ($change -notmatch 'left alone') { [void]$changes.Add($change) }
    }
    if ($updated.Changed) {
      if ($Analysis.ManifestSource -eq 'resource') {
        $written = Set-MsoaManifestInPlace -Path $targetExe -Xml $updated.Xml `
          -Offset $Analysis.Pe.ManifestOffset -Size $Analysis.Pe.ManifestSize
        if (-not $written.Ok) {
          Write-MsoaWarn ("manifest not rewritten: {0}" -f $written.Reason)
        }
        else {
          Write-MsoaOk 'manifest: rewritten in place'
        }
      }
      elseif ($Analysis.ManifestSource -eq 'sidecar') {
        Write-MsoaTextFile -Path ($targetExe + '.manifest') -Text $updated.Xml
        Write-MsoaOk 'manifest: sidecar rewritten'
      }
    }
    else {
      Write-MsoaNote 'manifest: nothing to lower'
    }
  }

  # Third-party steps run here: the copy is written and lowered, and everything
  # written after this point — the launcher, the record, the verification —
  # describes what a plugin left behind instead of what it replaced. A plugin
  # that fails is a warning; the translation stands.
  [void](Invoke-MsoaPluginStage -Stage 'post-translate' -App $targetDir -InputValue $PluginInput)

  # The launcher is what makes the copy behave like the Windows the app expects,
  # without touching the registry.
  $launcherText = New-Object System.Collections.ArrayList
  [void]$launcherText.Add('@echo off')
  [void]$launcherText.Add('rem Written by MSoA. Runs the translated copy with the compatibility layer')
  [void]$launcherText.Add('rem the app expects. Nothing is installed and nothing is left behind.')
  if ($layerNames.Count -gt 0) {
    [void]$launcherText.Add(('set "__COMPAT_LAYER={0}"' -f ($layerNames -join ' ')))
  }
  [void]$launcherText.Add(('start "" "%~dp0{0}" %*' -f [System.IO.Path]::GetFileName($targetExe)))
  Set-Content -LiteralPath $launcher -Value $launcherText -Encoding ASCII
  Write-MsoaOk ('launcher: {0}' -f [System.IO.Path]::GetFileName($launcher))

  if ($layerNames.Count -gt 0) {
    $value = Set-MsoaLayer -Path $targetExe -Layers $layerNames
    Write-MsoaOk ('compatibility layer recorded for the copy: {0}' -f $value)
  }

  # The imports the loader cannot satisfy are the reason an old app dies at
  # start-up with "the DLL could not be found". A build that is already on this
  # PC, or one an open-source project publishes, is copied next to the copy;
  # only what is still missing is reported. --no-fetch keeps this offline.
  $missingNames = @()
  foreach ($item in $Analysis.Libraries) {
    if ($item.State -eq 'missing') { $missingNames += $item.Name }
  }
  $unresolved = $missingNames
  if (-not $NoFetch -and $Analysis.Libraries.Count -gt 0) {
    $unresolved = @(Invoke-MsoaLibraryResolution -Libraries $Analysis.Libraries -Destination $targetDir -DryRun:$DryRun)
  }
  foreach ($name in $unresolved) { [void]$changes.Add(('missing library: {0}' -f $name)) }

  # --shim: what is still missing after the lookup gets a stub DLL beside the
  # copy, so the loader finds a file, the app starts, and only the feature that
  # needs it answers zero.
  $shimReport = $null
  if ($Shim -and $unresolved.Count -gt 0) {
    Write-MsoaStep 'shim'
    $shimReport = Invoke-MsoaShimForExe -ExePath $targetExe -Directory $targetDir `
      -DryRun:$DryRun -OnlyNames $unresolved
    if ($shimReport -and $shimReport.Targets.Count -gt 0) {
      foreach ($target in $shimReport.Targets) {
        [void]$changes.Add(('shim: {0} ({1} symbol(s), stubs return zero)' -f $target.Name, $target.Total))
      }
    }
  }

  $metadataDocument = @{
    schema   = 1
    tool     = ('msoa {0}' -f $script:MsoaVersion)
    date     = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
    kind     = 'exe'
    original = $source
    copy     = $targetExe
    backup   = $backup
    launcher = $launcher
    host     = (Get-MsoaHostDescription)
    target   = @{ build = $TargetBuild; label = (Get-MsoaBuildLabel $TargetBuild) }
    layers   = @($layerNames)
    shim     = @{
      libraries = $(if ($shimReport) { @($shimReport.Targets | ForEach-Object { $_.Name }) } else { @() })
      symbols   = $(if ($shimReport) { $shimReport.Symbols } else { 0 })
      verified  = $(if ($shimReport) { [bool]$shimReport.Verified } else { $false })
    }
    header   = @{
      osVersionBefore        = $Analysis.Pe.OsVersion
      osVersionAfter         = (Read-MsoaPeInfo -Path $targetExe).OsVersion
      subsystemVersionBefore = $Analysis.Pe.SubsystemVersion
      subsystemVersionAfter  = (Read-MsoaPeInfo -Path $targetExe).SubsystemVersion
    }
    changes  = @($changes)
  }
  Write-MsoaTextFile -Path $metadata -Text (ConvertTo-MsoaJson $metadataDocument)

  # Verify what was written, and say what did not hold.
  $failed = $false
  Write-MsoaStep 'verify'
  $after = Read-MsoaPeInfo -Path $targetExe
  if (-not $after.Valid) {
    Write-MsoaWarn 'the copy is not a readable PE file'
    $failed = $true
  }
  elseif (-not $NoPe -and (Compare-MsoaVersion $after.OsVersion (Get-MsoaOsVersionForBuild $TargetBuild)) -ne 0) {
    Write-MsoaWarn ('the copy advertises Windows {0}, expected {1}' -f $after.OsVersion, (Get-MsoaOsVersionForBuild $TargetBuild))
    $failed = $true
  }
  else {
    Write-MsoaOk ('the copy advertises Windows {0} (subsystem {1})' -f $after.OsVersion, $after.SubsystemVersion)
  }
  if ((Get-Item -LiteralPath $targetExe).Length -ne (Get-Item -LiteralPath $backup).Length) {
    Write-MsoaNote 'the copy differs in size from the original (a manifest was shortened)'
  }
  Write-MsoaOk ('backup: {0}' -f [System.IO.Path]::GetFileName($backup))
  Write-MsoaOk ('metadata: {0}' -f [System.IO.Path]::GetFileName($metadata))

  if ($Replace) {
    if ($failed) {
      Write-MsoaWarn 'the original was kept: the copy did not verify'
    }
    else {
      Remove-Item -LiteralPath $source -Force
      Write-MsoaOk 'the original was deleted (--replace)'
    }
  }

  $command = 'msoa run ' + (Quote-MsoaArg $targetExe)
  if ($layerNames.Count -gt 0) { $command = $command + ' --layer ' + ($layerNames -join ' ') }
  Write-MsoaLine ''
  Write-MsoaLine ('  run it with: {0}' -f $command)

  if ($strict -and $failed) { return 1 }
  return 0
}

function Invoke-MsoaTranslateMsix {
  param(
    $Analysis,
    [string]$OutputRoot,
    [int]$TargetBuild,
    [switch]$DryRun,
    [switch]$Force,
    [switch]$Strict,
    [switch]$NoPack,
    [string]$PluginInput = ''
  )

  $package = $Analysis.Msix
  $source = $Analysis.Path
  $name = $package.Name
  if (-not $name) { $name = [System.IO.Path]::GetFileNameWithoutExtension($source) }
  $safeName = ($name -replace '[^A-Za-z0-9._-]', '_')
  $folder = ('{0}_{1}_msoa' -f $safeName, $package.Version)
  $targetDir = Join-Path $OutputRoot $folder
  $packed = Join-Path $OutputRoot ($folder + '.msix')
  $metadata = Join-Path $targetDir '.msoa.json'

  Write-MsoaHeading 'MSoA translate'
  Write-MsoaField 'host' (Get-MsoaHostDescription)
  Write-MsoaField 'input' $source
  Write-MsoaField 'output' $targetDir
  Write-MsoaField 'target build' (Get-MsoaBuildLabel $TargetBuild)
  Write-MsoaField 'minimum now' ('{0} ({1})' -f $package.MinVersion, (Get-MsoaBuildLabel $package.MinBuild))

  if ($package.IsBundle) {
    Stop-Msoa 'a bundle has no TargetDeviceFamily of its own: unpack it and translate the .msix packages inside'
  }

  Write-MsoaStep 'plan'
  Write-MsoaLine ('  - AppxManifest.xml: MinVersion {0} -> 10.0.{1}.0' -f $package.MinVersion, $TargetBuild)
  Write-MsoaLine '  - strip AppxSignature.p7x (the signature cannot survive an edit)'
  if (-not $NoPack) {
    if (Test-MsoaCommand 'makeappx') {
      Write-MsoaLine ('  - repack with makeappx: {0}' -f [System.IO.Path]::GetFileName($packed))
    }
    else {
      Write-MsoaLine '  - makeappx is not installed: the unpacked folder can be registered in developer mode'
    }
  }

  if ($DryRun) {
    Write-MsoaNote 'dry run: nothing was written'
    return 0
  }

  if ((Test-Path -LiteralPath $targetDir) -and -not $Force) {
    Stop-Msoa ("{0} already exists (use --force to replace it)" -f $targetDir)
  }
  if ((Test-Path -LiteralPath $targetDir)) { Remove-Item -LiteralPath $targetDir -Recurse -Force }
  New-Item -ItemType Directory -Path $targetDir -Force | Out-Null

  Expand-MsoaMsix -Path $source -Destination $targetDir
  Write-MsoaOk 'package unpacked'

  $manifestPath = Join-Path $targetDir 'AppxManifest.xml'
  $manifestText = [System.IO.File]::ReadAllText($manifestPath)
  $updated = Update-MsoaMsixManifest -Xml $manifestText -TargetBuild $TargetBuild
  if ($updated.Changed) {
    [System.IO.File]::WriteAllText($manifestPath, $updated.Xml, (New-Object System.Text.UTF8Encoding($false)))
    foreach ($change in $updated.Changes) { Write-MsoaOk $change }
  }
  else {
    Write-MsoaNote 'MinVersion already satisfies the target; nothing to lower'
  }

  $blockMap = Join-Path $targetDir 'AppxBlockMap.xml'
  if (Test-Path -LiteralPath $blockMap) {
    Remove-Item -LiteralPath $blockMap -Force
    Write-MsoaNote 'AppxBlockMap.xml removed: its hashes describe the files before the edit'
  }
  if (Test-Path -LiteralPath (Join-Path $targetDir 'AppxSignature.p7x')) {
    Remove-Item -LiteralPath (Join-Path $targetDir 'AppxSignature.p7x') -Force
    Write-MsoaNote 'AppxSignature.p7x removed'
  }

  # The plugin stage runs before the repack, so what a plugin changes travels
  # inside the package and into the record written below.
  [void](Invoke-MsoaPluginStage -Stage 'post-translate' -App $targetDir -InputValue $PluginInput)

  $packedResult = ''
  if (-not $NoPack -and (Test-MsoaCommand 'makeappx')) {
    try {
      & makeappx pack /d $targetDir /p $packed /o | Out-Null
      if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $packed)) {
        Write-MsoaOk ('repacked: {0}' -f $packed)
        $packedResult = $packed
      }
      else {
        Write-MsoaWarn 'makeappx did not produce a package; the unpacked folder is the result'
      }
    }
    catch {
      Write-MsoaWarn ('makeappx failed: {0}' -f $_.Exception.Message)
    }
  }

  $metadataDocument = @{
    schema     = 1
    tool       = ('msoa {0}' -f $script:MsoaVersion)
    date       = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
    kind       = 'msix'
    original   = $source
    folder     = $targetDir
    package    = $packedResult
    host       = (Get-MsoaHostDescription)
    identity   = $package.Name
    version    = $package.Version
    target     = @{ build = $TargetBuild; label = (Get-MsoaBuildLabel $TargetBuild) }
    gateBefore = $package.MinVersion
    gateAfter  = $updated.Xml
    changes    = @($updated.Changes)
  }
  Write-MsoaTextFile -Path $metadata -Text (ConvertTo-MsoaJson $metadataDocument)

  Write-MsoaStep 'verify'
  $check = Get-MsoaMsixInfo -Path $targetDir
  $ok = ($check.MinBuild -le $TargetBuild) -and (-not $check.Error)
  if ($ok) {
    Write-MsoaOk ('the package now asks for {0}' -f (Get-MsoaBuildLabel $check.MinBuild))
  }
  else {
    Write-MsoaWarn ('the rewritten manifest still asks for {0}' -f $check.MinVersion)
  }

  Write-MsoaStep 'next'
  Write-MsoaLine '  The package is unsigned now. Install the copy with one of:'
  if ($packedResult) {
    Write-MsoaLine ('    Add-AppxPackage -Path {0}' -f (Quote-MsoaArg $packedResult))
  }
  Write-MsoaLine ('    Add-AppxPackage -Register {0}' -f (Quote-MsoaArg (Join-Path $targetDir 'AppxManifest.xml')))
  Write-MsoaLine '  The second form needs developer mode and installs the folder as it is.'
  Write-MsoaLine '  To sign it again, use signtool with a certificate you own.'
  Write-MsoaLine ''
  Write-MsoaLine ('  inspect it with: msoa inspect {0}' -f (Quote-MsoaArg $targetDir))

  if ($strict -and -not $ok) { return 1 }
  return 0
}

# ---------------------------------------------------------------------------
# install
# ---------------------------------------------------------------------------

function Invoke-MsoaInstall {
  param([string[]]$Arguments = @())

    $parsed = Get-MsoaParseOptions -Arguments $Arguments -ValueOptions @(
    '--target', '-t', '--output', '-o', '--layer', '--manifest-os', '--repo', '--url'
  ) -FlagOptions @(
    '--as-invoker', '--no-pe', '--replace', '--force', '-f', '--dry-run', '-n',
    '--strict', '--no-pack', '--desktop', '--no-desktop', '--fetch', '--no-fetch', '--shim'
  )
  if ($parsed.Positional.Count -eq 0) {
    Stop-Msoa 'usage: msoa install <app.exe|package.msix> [options]'
  }
  $input = $parsed.Positional[0]
  $options = $parsed.Options

  # install is translate, then register the result: same options, one step.
  $translateArguments = @($input)
  foreach ($name in $options.Keys) {
    # Desktop icons are an install decision; translate has no such option.
    if ($name -ieq '--desktop' -or $name -ieq '--no-desktop') { continue }
    $value = $options[$name]
    if ($value -is [bool]) {
      if ($value) { $translateArguments += $name }
    }
    else {
      $translateArguments += $name
      $translateArguments += [string]$value
    }
  }
  if (-not (Test-MsoaOption $options '--force') -and -not (Test-MsoaOption $options '-f')) {
    $translateArguments += '--force'
  }

  $code = Invoke-MsoaTranslate -Arguments $translateArguments
  if ($code -ne 0) { return $code }
  if (Test-MsoaOption $options '--dry-run') { return 0 }

  [void](Invoke-MsoaAnalyze $input)
  $an = Get-MsoaAnalysis
  if ($an.Kind -ne 'msix') { return 0 }

  $package = $an.Msix
  $safeName = ($package.Name -replace '[^A-Za-z0-9._-]', '_')
  $outputRoot = Get-MsoaOption $options '--output'
  if (-not $outputRoot) { $outputRoot = Get-MsoaOption $options '-o' }
  if (-not $outputRoot) { $outputRoot = $script:MsoaDefaultOutput }
  $folder = Join-Path (Resolve-MsoaPath $outputRoot) ('{0}_{1}_msoa' -f $safeName, $package.Version)
  $manifest = Join-Path $folder 'AppxManifest.xml'

  Write-MsoaStep 'install'
  if (-not $script:MsoaIsWindows) {
    Write-MsoaNote ('not a Windows host: install it with Add-AppxPackage -Register {0}' -f (Quote-MsoaArg $manifest))
    return 0
  }
  if (-not (Test-MsoaCommand 'Add-AppxPackage')) {
    Write-MsoaWarn 'Add-AppxPackage is not available in this PowerShell; register the folder by hand'
    return 0
  }
  try {
    Add-AppxPackage -Register $manifest -ErrorAction Stop
    Write-MsoaOk 'the package is registered for this user'
  }
  catch {
    Write-MsoaWarn ('Add-AppxPackage failed: {0}' -f $_.Exception.Message)
    Write-MsoaNote 'developer mode is required to register an unsigned package'
    return 1
  }

  # Same promise as on macOS: install leaves a launcher on the Desktop that
  # keeps the app's own icon. It points at the registered executable, and the
  # link is named after the app so it is obvious it is the MSoA copy.
  if (-not (Test-MsoaOption $options '--no-desktop')) {
    try {
      $installed = Get-AppxPackage -Name $package.Name -ErrorAction SilentlyContinue |
        Select-Object -First 1
      $installRoot = $folder
      if ($installed -and $installed.InstallLocation) { $installRoot = $installed.InstallLocation }
      $manifestText = [System.IO.File]::ReadAllText((Join-Path $installRoot 'AppxManifest.xml'))
      $exeRel = ''
      if ($manifestText -match '<Application[^>]*Executable="([^"]+)"') { $exeRel = $Matches[1] }
      if (-not $exeRel) { throw 'no executable in the manifest' }
      $exe = Join-Path $installRoot ($exeRel -replace '/', '\')
      if (-not (Test-Path -LiteralPath $exe)) { throw ('{0} does not exist' -f $exe) }
      $desktop = [Environment]::GetFolderPath('Desktop')
      if (-not $desktop) { throw 'no Desktop folder' }
      $link = Join-Path $desktop ('{0} (MSoA).lnk' -f $package.Name)
      $shell = New-Object -ComObject WScript.Shell
      try {
        $shortcut = $shell.CreateShortcut($link)
        $shortcut.TargetPath = $exe
        $shortcut.WorkingDirectory = $installRoot
        $shortcut.IconLocation = $exe
        $shortcut.Save()
      }
      finally {
        try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell) } catch { }
      }
      Write-MsoaOk ('desktop icon: {0}' -f $link)
    }
    catch {
      Write-MsoaWarn ('could not create the desktop icon: {0}' -f $_.Exception.Message)
    }
  }
  return 0
}

# ---------------------------------------------------------------------------
# run
# ---------------------------------------------------------------------------

function Invoke-MsoaRun {
  param([string[]]$Arguments = @())

  $parsed = Get-MsoaParseOptions -Arguments $Arguments -ValueOptions @('--layer') -FlagOptions @('--wait', '--no-layer')
  if ($parsed.Positional.Count -eq 0) {
    Stop-Msoa 'usage: msoa run <app.exe> [--layer WIN7RTM] [--wait] [-- <args>]'
  }
  $targetPath = $parsed.Positional[0]
  $options = $parsed.Options
  $path = Resolve-MsoaPath $targetPath
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
    Stop-Msoa ("cannot find {0}" -f $targetPath)
  }

  $layerNames = @()
  if (-not (Test-MsoaOption $options '--no-layer')) {
    $requested = Get-MsoaOption $options '--layer'
    if ($requested -and $requested -ne 'auto') {
      $layerNames = @($requested -split '[,\s]+' | Where-Object { $_ })
    }
    else {
      try {
        [void](Invoke-MsoaAnalyze $path)
        $suggested = Get-MsoaLayerSuggestion
        if ($suggested) { $layerNames = @($suggested) }
      }
      catch {
        $layerNames = @()
      }
    }
  }

  foreach ($name in $layerNames) {
    if (-not (Test-MsoaLayerName $name)) {
      Write-MsoaNote ("{0} is not a layer MSoA knows; Windows applies only the ones it ships" -f $name)
    }
  }

  Write-MsoaHeading 'MSoA run'
  Write-MsoaField 'input' $path
  if ($layerNames.Count -gt 0) {
    Write-MsoaField 'layer' (($layerNames -join ' '))
    foreach ($name in $layerNames) {
      $reports = Get-MsoaLayerReports $name
      if ($reports) { Write-MsoaNote ('the app will see Windows {0}' -f $reports) }
    }
  }
  else {
    Write-MsoaField 'layer' 'none'
  }
  if ($parsed.Extra.Count -gt 0) {
    Write-MsoaField 'arguments' ($parsed.Extra -join ' ')
  }

  $previous = $env:__COMPAT_LAYER
  try {
    if ($layerNames.Count -gt 0) {
      $env:__COMPAT_LAYER = ($layerNames -join ' ')
    }
    $startArguments = @{
      FilePath = $path
      PassThru = $true
    }
    if ($parsed.Extra.Count -gt 0) { $startArguments.ArgumentList = $parsed.Extra }
    if (Test-MsoaOption $options '--wait') { $startArguments.Wait = $true }
    $process = Start-Process @startArguments
  }
  catch {
    Write-MsoaWarn ('could not start {0}: {1}' -f $path, $_.Exception.Message)
    return 1
  }
  finally {
    if ($null -eq $previous) { Remove-Item Env:__COMPAT_LAYER -ErrorAction SilentlyContinue }
    else { $env:__COMPAT_LAYER = $previous }
  }

  if (Test-MsoaOption $options '--wait') {
    $process.Refresh()
    $code = $process.ExitCode
    Write-MsoaOk ('exited with {0}' -f $code)
    return $code
  }
  Write-MsoaOk ('started (pid {0})' -f $process.Id)
  return 0
}

# ---------------------------------------------------------------------------
# revert
# ---------------------------------------------------------------------------

function Invoke-MsoaRevert {
  param([string[]]$Arguments = @())

  $parsed = Get-MsoaParseOptions -Arguments $Arguments -FlagOptions @('--keep-layer')
  if ($parsed.Positional.Count -eq 0) {
    Stop-Msoa 'usage: msoa revert <translated folder|file>'
  }
  $path = Resolve-MsoaPath $parsed.Positional[0]
  if (-not (Test-Path -LiteralPath $path)) { Stop-Msoa ("cannot find {0}" -f $parsed.Positional[0]) }

  $directory = $path
  if (Test-Path -LiteralPath $path -PathType Leaf) { $directory = Split-Path -Parent $path }

  $backups = @(Get-ChildItem -LiteralPath $directory -Filter '*.msoa-orig' -ErrorAction SilentlyContinue)
  if ($backups.Count -eq 0) {
    Write-MsoaHeading 'MSoA revert'
    Write-MsoaWarn ('no .msoa-orig backup in {0}: nothing MSoA changed lives here' -f $directory)
    return 1
  }

  Write-MsoaHeading 'MSoA revert'
  $restored = 0
  foreach ($backup in $backups) {
    $base = $backup.Name.Substring(0, $backup.Name.Length - '.msoa-orig'.Length)
    $candidates = @(Get-ChildItem -LiteralPath $directory -Filter ($base + '.*') -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -match '^\.(exe|dll|scr|com)$' })
    if ($candidates.Count -eq 0) {
      Write-MsoaWarn ('no executable beside {0}' -f $backup.Name)
      continue
    }
    $target = $candidates[0].FullName
    Copy-MsoaFile -From $backup.FullName -To $target
    Write-MsoaOk ('restored {0}' -f $candidates[0].Name)
    $restored++

    if (-not (Test-MsoaOption $parsed.Options '--keep-layer')) {
      if (Remove-MsoaLayer -Path $target) {
        Write-MsoaOk ('compatibility layer removed for {0}' -f $candidates[0].Name)
      }
    }
    $record = Join-Path $directory ($base + '.msoa-shim')
    if (Test-Path -LiteralPath $record) {
      $stubs = Invoke-MsoaRevertShimFor -RecordPath $record
      if ($stubs -gt 0) { Write-MsoaOk ('removed {0} stub DLL(s) the translation added' -f $stubs) }
    }
    foreach ($extra in @(($base + '.msoa.cmd'), ($base + '.msoa.json'))) {
      $candidate = Join-Path $directory $extra
      if (Test-Path -LiteralPath $candidate) { Remove-Item -LiteralPath $candidate -Force }
    }
  }
  if ($restored -eq 0) { return 1 }
  Write-MsoaLine ''
  Write-MsoaLine '  The copy is back to the file it was translated from.'
  return 0
}
