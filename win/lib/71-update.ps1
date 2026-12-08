# MSoA for Windows — msoa update and msoa update-all.
#
# On macOS `msoa update` reads the app's own Sparkle feed. Windows apps do not
# publish one, and inventing a source would be guessing: so this command needs
# to be told where the new package comes from, and says so honestly when it has
# not been.
#
# Three sources, in this order:
#
#   --repo owner/name     the newest GitHub release of that repository
#   --url <url>           one direct download
#   the origin recorded by a previous translation (`msoa translate --repo`,
#   `--url`), read back from the report `msoa history` lists
#
# `msoa update-all` walks those same reports: on macOS the registry of
# translated apps lives in a file of its own, here it is `msoa history`.
#
# Nothing is installed silently. An .exe is swapped in only after the new
# translation succeeded, the old copy is kept as <name>.msoa-old, and an MSIX is
# translated and then handed back: registering a modified package needs
# developer mode or a certificate of your own, which is not something a command
# should do behind your back.

# ---------------------------------------------------------------------------
# what an app is
# ---------------------------------------------------------------------------

# Get-MsoaPeFileVersion — the version resource of an .exe, as Windows reads it.
# Wrapped in its own function so the suite can stand in for it on a host that
# has no version resources to read.
function Get-MsoaPeFileVersion {
  param([string]$Path = '')

  if (-not $Path) { return '' }
  try {
    $info = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
    if ($info) {
      if ($info.FileVersion) { return ([string]$info.FileVersion).Trim() }
      if ($info.ProductVersion) { return ([string]$info.ProductVersion).Trim() }
    }
  }
  catch {
    return ''
  }
  return ''
}

# Get-MsoaUpdateKind — exe, msix, or nothing this command can update.
function Get-MsoaUpdateKind {
  param([string]$Path = '')

  if (-not $Path) { return '' }
  if ($Path -match '(?i)\.(msix|appx)$') { return 'msix' }
  if ($Path -match '(?i)\.msixbundle$') { return 'bundle' }
  if ($Path -match '(?i)\.exe$') { return 'exe' }
  return ''
}

# Get-MsoaAppVersion — what the app on this PC is now.
function Get-MsoaAppVersion {
  param([string]$Path = '', [string]$Kind = '')

  if (-not $Path) { return '' }
  if ($Kind -eq 'msix') {
    $info = Get-MsoaMsixInfo -Path $Path
    if ($info -and $info.Version) { return ([string]$info.Version).Trim() }
    return ''
  }
  return (Get-MsoaPeFileVersion -Path $Path)
}

# New-MsoaUpdateTarget — the fields every caller needs for a path that exists.
function New-MsoaUpdateTarget {
  param([string]$Path = '')

  $result = @{
    Ok = $false; Missing = $false; Message = ''; Kind = ''
    AppPath = ''; Folder = ''; Name = ''; Origin = ''; Reports = @(); Candidates = @()
  }
  if (-not $Path) {
    $result.Missing = $true
    $result.Message = 'copy is gone'
    return $result
  }
  if (-not (Test-Path -LiteralPath $Path)) {
    $result.Missing = $true
    $result.Message = 'copy is gone'
    return $result
  }
  $kind = ''
  $folder = ''
  $name = ''
  if (Test-Path -LiteralPath $Path -PathType Container) {
    $manifest = Join-Path $Path 'AppxManifest.xml'
    if (Test-Path -LiteralPath $manifest -PathType Leaf) {
      $kind = 'msix'
      $folder = $Path
      $name = [System.IO.Path]::GetFileName($Path.TrimEnd('\', '/'))
      if (-not $name) { $name = 'package' }
    }
    else {
      $result.Message = ('{0} is a folder without a package manifest in it: name the file you mean' -f $Path)
      return $result
    }
  }
  else {
    $kind = Get-MsoaUpdateKind $Path
    if ($kind -eq 'bundle') {
      $result.Message = 'a bundle has several packages inside: unpack it and name the package you want'
      return $result
    }
    if (-not $kind) {
      $result.Message = ('{0} is not something MSoA updates: .exe, .msix, .appx or a folder' -f $Path)
      return $result
    }
    $folder = Split-Path -Parent $Path
    $name = [System.IO.Path]::GetFileNameWithoutExtension($Path)
  }

  $result.Ok = $true
  $result.Kind = $kind
  $result.AppPath = $Path
  $result.Folder = $folder
  $result.Name = $name
  return $result
}

# Get-MsoaUpdateReports — every report `msoa history` writes, newest first, with
# the fields this command needs. The parsing of `input` and `result` is the one
# history uses; `output` and `origin` are additional lines, not replacements.
function Get-MsoaUpdateReports {
  $list = @()
  $dir = Join-Path $script:MsoaStateDir 'reports'
  if (-not (Test-Path -LiteralPath $dir)) { return $list }
  $files = @(Get-ChildItem -LiteralPath $dir -Filter '*.log' -ErrorAction SilentlyContinue |
      Sort-Object -Property LastWriteTime -Descending)
  foreach ($file in $files) {
    $entry = @{ Path = $file.FullName; Input = ''; Output = ''; Result = ''; Origin = '' }
    foreach ($line in (Get-Content -LiteralPath $file.FullName -ErrorAction SilentlyContinue)) {
      if ($line -match '^input\s*:\s*(.+)$') { $entry.Input = $Matches[1].Trim() }
      elseif ($line -match '^\s*output\s*:\s*(.+)$') { $entry.Output = $Matches[1].Trim() }
      elseif ($line -match '^result\s*:\s*(.+)$') { $entry.Result = $Matches[1].Trim() }
      elseif ($line -match '^\s*origin\s*:\s*(.+)$') { $entry.Origin = $Matches[1].Trim() }
    }
    $list += $entry
  }
  return $list
}

# Get-MsoaUpdateRegistry — the apps `msoa update-all` walks: one entry per
# translated app, the newest report for each, in a stable order.
function Get-MsoaUpdateRegistry {
  $byInput = @{}
  $order = @()
  foreach ($report in @(Get-MsoaUpdateReports)) {
    if (-not $report.Input) { continue }
    $key = $report.Input.ToLower()
    if ($byInput.ContainsKey($key)) { continue }
    $byInput[$key] = $report
    $order += $key
  }
  $sorted = @($order | Sort-Object)
  $list = @()
  foreach ($key in $sorted) { $list += $byInput[$key] }
  return $list
}

# Get-MsoaOriginRepo / Get-MsoaOriginUrl — what a recorded origin names.
function Get-MsoaOriginRepo {
  param([string]$Origin = '')
  if ($Origin -match '^repo\s+(\S.*)$') { return $Matches[1].Trim() }
  return ''
}

function Get-MsoaOriginUrl {
  param([string]$Origin = '')
  if ($Origin -match '^url\s+(\S.*)$') { return $Matches[1].Trim() }
  return ''
}

# Resolve-MsoaUpdateTarget — the app a single `msoa update` is about, from a path
# or a name found in the reports. Ok = $false with a message when it cannot be.
function Resolve-MsoaUpdateTarget {
  param([string]$Argument = '')

  $result = @{
    Ok       = $false
    Message  = ''
    Kind     = ''
    AppPath  = ''
    Folder   = ''
    Name     = ''
    Origin   = ''
    Reports  = @()
    Candidates = @()
  }
  if (-not $Argument) {
    $result.Message = 'update needs an app or the name of one already translated'
    return $result
  }

  $direct = $Argument
  if (-not (Test-Path -LiteralPath $direct)) { $direct = (Resolve-MsoaPath $Argument) }
  if (Test-Path -LiteralPath $direct) {
    $path = $direct
    if (Test-Path -LiteralPath $path -PathType Container) {
      $inside = @(Get-ChildItem -LiteralPath $path -ErrorAction SilentlyContinue |
          Where-Object { -not $_.PSIsContainer -and (Get-MsoaUpdateKind $_.FullName) -ne '' -and (Get-MsoaUpdateKind $_.FullName) -ne 'bundle' })
      if ($inside.Count -eq 0) {
        $result.Message = ('nothing MSoA can update inside {0}: expected an .exe, .msix or .appx' -f $path)
        return $result
      }
      if ($inside.Count -gt 1) {
        $result.Message = ('{0} holds {1} files MSoA could update: name the one you mean' -f $path, $inside.Count)
        foreach ($item in $inside) { $result.Candidates += $item.FullName }
        return $result
      }
      $path = $inside[0].FullName
    }
    return (New-MsoaUpdateTarget -Path $path)
  }

  # Not a path: an app already translated, looked up by the name of its input.
  if ($Argument -match '[\\/]' -or $Argument -match '(?i)\.(exe|msix|appx|msixbundle)$') {
    $result.Message = ('no such file: {0}' -f $Argument)
    return $result
  }
  $matches = @()
  $seen = @()
  foreach ($report in @(Get-MsoaUpdateReports)) {
    if (-not $report.Input) { continue }
    $stem = [System.IO.Path]::GetFileNameWithoutExtension($report.Input)
    if ($stem -ne $Argument -and $report.Input -ne $Argument) { continue }
    if ($seen -contains $report.Input) { continue }
    $seen += $report.Input
    $matches += $report
  }
  if ($matches.Count -eq 0) {
    $result.Message = ('no translation of {0} is recorded in msoa history' -f $Argument)
    return $result
  }

  # A record whose copy is gone names nothing to update: an update translates
  # into a temporary folder first, and that report outlives the folder.
  $live = @()
  foreach ($report in $matches) {
    if ($report.Output -and (Test-Path -LiteralPath $report.Output)) { $live += $report }
  }
  if ($live.Count -gt 0) { $matches = $live }
  if ($matches.Count -gt 1) {
    $result.Message = ('{0} matches {1} translations: name the one you mean' -f $Argument, $matches.Count)
    foreach ($report in $matches) { $result.Candidates += ('{0}  (translated to {1})' -f $report.Input, $report.Output) }
    return $result
  }

  $report = $matches[0]
  if (-not $report.Output) {
    $result.Message = ('the report for {0} does not say where the copy went: name a path instead' -f $Argument)
    return $result
  }
  if (-not (Test-Path -LiteralPath $report.Output)) {
    $result.Message = ('the copy of {0} MSoA translated is gone: {1}' -f $Argument, $report.Output)
    return $result
  }
  $target = New-MsoaUpdateTarget -Path $report.Output
  if ($target.Ok) {
    $target.Origin = $report.Origin
    $target.Reports = @($matches)
  }
  return $target
}

# ---------------------------------------------------------------------------
# the source of a newer package
# ---------------------------------------------------------------------------

# Read-MsoaReleaseInfo — the newest release of a repository, through the shared
# network layer (retries, mirror, MSOA_OFFLINE, the optional GitHub token).
function Read-MsoaReleaseInfo {
  param([string]$Repo = '')

  $info = @{ Error = ''; Tag = ''; Version = ''; Label = ''; Assets = @() }
  if (-not $Repo) {
    $info.Error = 'no repository given'
    return $info
  }
  $temp = New-MsoaTempDir
  $file = Join-Path $temp 'release.json'
  $uri = 'https://api.github.com/repos/{0}/releases/latest' -f $Repo
  if (-not (Get-MsoaNetFetch -Uri $uri -OutFile $file)) {
    $info.Error = ('could not read the latest release of {0}: {1}' -f $Repo, $script:NET_Error)
    return $info
  }
  $document = $null
  try {
    $document = ConvertFrom-MsoaJson -Text (Read-MsoaTextFile -Path $file)
  }
  catch {
    $info.Error = ('the release JSON of {0} is not readable' -f $Repo)
    return $info
  }
  $info.Tag = [string](Get-MsoaJsonProperty -Data $document -Name 'tag_name')
  $info.Label = [string](Get-MsoaJsonProperty -Data $document -Name 'name')
  if ($info.Tag -match '^[vV][0-9]') {
    $info.Version = $info.Tag.Substring(1)
  }
  else {
    $info.Version = $info.Tag
  }
  $assets = @()
  foreach ($item in @(Get-MsoaJsonProperty -Data $document -Name 'assets')) {
    if (-not $item) { continue }
    $name = [string](Get-MsoaJsonProperty -Data $item -Name 'name')
    if (-not $name) { continue }
    $assets += @{
      Name = $name
      Url  = [string](Get-MsoaJsonProperty -Data $item -Name 'browser_download_url')
      Size = [string](Get-MsoaJsonProperty -Data $item -Name 'size')
    }
  }
  $info.Assets = @($assets)
  return $info
}

# Select-MsoaUpdateAsset — the one to download.
#
# Only packages: .exe, .msix, .msixbundle, .appx, .zip. A .pdb never counts.
# The kind of package the app itself is comes first, then the machine's own
# architecture when a name says one, then an .msix/.appx over a .zip, then the
# first one.
function Select-MsoaUpdateAsset {
  param($Assets = @(), [string]$Filter = '', [string]$Arch = '', [string]$Kind = '')

  $result = @{ Asset = $null; Seen = @(); Suitable = @() }
  foreach ($asset in $Assets) {
    if (-not $asset) { continue }
    $result.Seen += [string]$asset.Name
  }
  $ranked = @()
  foreach ($asset in $Assets) {
    if (-not $asset) { continue }
    $name = [string]$asset.Name
    if (-not $name) { continue }
    if ($name -match '(?i)\.pdb$') { continue }
    if ($name -notmatch '(?i)\.(exe|msix|msixbundle|appx|zip)$') { continue }
    if ($Filter -and $name.IndexOf($Filter, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
    $result.Suitable += $name

    $score = 0
    $namesArch = [bool]($name -match '(?i)(x86|x64|amd64|arm64|aarch64)')
    if ($namesArch) {
      $mine = $false
      if ($Arch) {
        if ($name -match [regex]::Escape($Arch)) { $mine = $true }
        elseif ($Arch -eq 'x64' -and $name -match '(?i)amd64') { $mine = $true }
        elseif ($Arch -eq 'arm64' -and $name -match '(?i)aarch64') { $mine = $true }
      }
      if ($mine) { $score = $score + 4 }
      else { $score = $score - 2 }
    }
    # The package has to fit the app being updated: an .exe is replaced by an
    # .exe, a package by a package.
    if ($Kind -eq 'exe' -and $name -match '(?i)\.exe$') { $score = $score + 3 }
    if ($Kind -eq 'msix' -and $name -match '(?i)\.(msix|msixbundle|appx)$') { $score = $score + 3 }
    if ($name -match '(?i)\.(msix|msixbundle|appx)$') { $score = $score + 2 }
    if ($name -match '(?i)\.zip$') { $score = $score + 0 }
    $ranked += @{ Asset = $asset; Score = $score }
  }

  if ($ranked.Count -eq 0) { return $result }
  $best = $ranked[0]
  foreach ($entry in $ranked) {
    if ($entry.Score -gt $best.Score) { $best = $entry }
  }
  $result.Asset = $best.Asset
  return $result
}

# Get-MsoaUpdateDownloadName — the file name to keep for a download.
function Get-MsoaUpdateDownloadName {
  param([string]$Url = '', [string]$Fallback = 'package')

  $name = $Fallback
  if ($Url) {
    $path = ($Url -split '\?')[0]
    $leaf = $path.Substring($path.LastIndexOf('/') + 1)
    if ($leaf) { $name = $leaf }
  }
  $name = $name -replace '[^A-Za-z0-9._-]', '_'
  if (-not $name) { $name = $Fallback }
  return $name
}

# Invoke-MsoaUpdateTranslate — translate in a child shell, so a failure inside
# translate cannot take this command's process down with it and can be reported.
function Invoke-MsoaUpdateTranslate {
  param([string[]]$Arguments = @(), [switch]$Silent)

  $shell = ''
  try { $shell = (Get-Process -Id $PID).Path } catch { $shell = '' }
  if (-not $shell) { return @{ Code = 1; Error = 'cannot find the PowerShell that runs MSoA' } }
  $entry = Join-Path (Join-Path $script:MsoaRoot 'bin') 'msoa.ps1'
  if (-not (Test-Path -LiteralPath $entry -PathType Leaf)) {
    return @{ Code = 1; Error = ('the entry point is missing: {0}' -f $entry) }
  }

  $previous = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    if ($Silent) {
      # update-all prints one line per app; the whole translation report would
      # bury it. A failing app can be run on its own to see the rest.
      $null = & $shell -NoProfile -ExecutionPolicy Bypass -File $entry @Arguments 2>&1
    }
    else {
      # Out-Host: the child's report belongs on the screen, not folded into this
      # function's return value.
      & $shell -NoProfile -ExecutionPolicy Bypass -File $entry @Arguments | Out-Host
    }
    $code = $LASTEXITCODE
  }
  finally {
    $ErrorActionPreference = $previous
  }
  return @{ Code = $code; Error = '' }
}

# ---------------------------------------------------------------------------
# one app
# ---------------------------------------------------------------------------

# Write-MsoaUpdateLine — the one place an update prints, so update-all can run
# exactly the same code silently and print its own table instead.
function Write-MsoaUpdateLine {
  param([bool]$Echo = $true, [string]$Kind = 'line', [string]$Name = '', [string]$Text = '')

  if (-not $Echo) { return }
  switch ($Kind) {
    'field' { Write-MsoaField $Name $Text }
    'step' { Write-MsoaStep $Text }
    'ok' { Write-MsoaOk $Text }
    'warn' { Write-MsoaWarn $Text }
    'note' { Write-MsoaNote $Text }
    default { Write-MsoaLine $Text }
  }
}

# New-MsoaUpdateResult — what one app's update came to.
function New-MsoaUpdateResult {
  param([string]$Name = '', [string]$Status = 'failed', [string]$From = '', [string]$To = '', [string]$Message = '')

  return @{
    Name        = $Name
    Status      = $Status
    From        = $From
    To          = $To
    Message     = $Message
    Destination = ''
    Handover    = ''
    Source      = ''
    AppPath     = ''
  }
}

# Invoke-MsoaUpdateOne — check, download and translate one app. The same code
# for `msoa update` and `msoa update-all`; -Echo decides who prints, and the
# result is the same either way.
function Invoke-MsoaUpdateOne {
  param(
    $Target = $null,
    [string]$Repo = '',
    [string]$Url = '',
    [string]$Filter = '',
    [switch]$Check,
    [switch]$DryRun,
    [switch]$Echo,
    [string]$Argument = ''
  )

  $say = [bool]$Echo
  $result = New-MsoaUpdateResult -Name $Target.Name

  # Where the new package comes from: what the user says, then what the report
  # remembers, then nothing — and nothing is not a guess.
  $sourceRepo = $Repo
  $sourceUrl = $Url
  $originKind = ''
  if (-not $sourceRepo -and -not $sourceUrl) {
    $recordedRepo = Get-MsoaOriginRepo $Target.Origin
    $recordedUrl = Get-MsoaOriginUrl $Target.Origin
    if ($recordedRepo) { $sourceRepo = $recordedRepo; $originKind = 'report' }
    elseif ($recordedUrl) { $sourceUrl = $recordedUrl; $originKind = 'report' }
  }
  if (-not $sourceRepo -and -not $sourceUrl) {
    Write-MsoaUpdateLine $say 'field' 'source' 'none recorded'
    Write-MsoaUpdateLine $say 'warn' '' 'Windows apps do not publish an update feed: MSoA does not know where this one is downloaded from'
    Write-MsoaUpdateLine $say 'note' '' 'name it: msoa update <app> --repo owner/name   (a GitHub release)'
    Write-MsoaUpdateLine $say 'note' '' 'or:     msoa update <app> --url <url>        (one file you point at)'
    Write-MsoaUpdateLine $say 'note' '' 'or download it yourself and run: msoa install <file>'
    $result.Status = 'failed'
    $result.Message = 'no source recorded'
    return $result
  }
  if ($sourceRepo) {
    $result.Source = 'repo ' + $sourceRepo
    Write-MsoaUpdateLine $say 'field' 'source' $result.Source
    if ($originKind -eq 'report') { Write-MsoaUpdateLine $say 'note' '' 'from the origin the translation recorded' }
  }
  else {
    $result.Source = 'url ' + $sourceUrl
    Write-MsoaUpdateLine $say 'field' 'source' $result.Source
    if ($originKind -eq 'report') { Write-MsoaUpdateLine $say 'note' '' 'from the origin the translation recorded' }
  }

  $currentVersion = Get-MsoaAppVersion -Path $Target.AppPath -Kind $Target.Kind
  $result.From = $currentVersion
  if ($currentVersion) { Write-MsoaUpdateLine $say 'field' 'current version' $currentVersion }
  else { Write-MsoaUpdateLine $say 'field' 'current version' 'unknown' }

  $remoteVersion = ''
  $asset = $null
  if ($sourceRepo) {
    $release = Read-MsoaReleaseInfo -Repo $sourceRepo
    if ($release.Error) {
      Write-MsoaUpdateLine $say 'warn' '' $release.Error
      $result.Status = 'failed'
      $result.Message = $release.Error
      return $result
    }
    $remoteVersion = $release.Version
    $result.To = $remoteVersion
    if ($release.Label -and $release.Label -ne $release.Tag) {
      Write-MsoaUpdateLine $say 'field' 'release' ('{0} ({1})' -f $release.Tag, $release.Label)
    }
    else {
      Write-MsoaUpdateLine $say 'field' 'release' $release.Tag
    }
    if (-not $remoteVersion) {
      Write-MsoaUpdateLine $say 'warn' '' 'the release has no version tag MSoA can read: nothing to compare'
      $result.Status = 'failed'
      $result.Message = 'the release has no version tag'
      return $result
    }
    $selection = Select-MsoaUpdateAsset -Assets $release.Assets -Filter $Filter -Arch ([string](Get-MsoaHostArch)) -Kind $Target.Kind
    if (-not $selection.Asset) {
      if ($release.Assets.Count -eq 0) {
        Write-MsoaUpdateLine $say 'warn' '' ('the release {0} publishes no asset' -f $release.Tag)
        $result.Status = 'failed'
        $result.Message = 'the release publishes no asset'
        return $result
      }
      Write-MsoaUpdateLine $say 'warn' '' 'no asset of that release is a package MSoA can use'
      if ($Filter) { Write-MsoaUpdateLine $say 'note' '' ('--asset {0} ruled out everything else' -f $Filter) }
      foreach ($name in $selection.Seen) {
        $mark = ''
        if ($Filter -and $name.IndexOf($Filter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $mark = ' (matched --asset)' }
        Write-MsoaUpdateLine $say 'line' '' ('  - {0}{1}' -f $name, $mark)
      }
      Write-MsoaUpdateLine $say 'note' '' 'assets MSoA can use end in .exe, .msix, .msixbundle, .appx or .zip'
      $result.Status = 'failed'
      $result.Message = 'no asset of that release is a package MSoA can use'
      return $result
    }
    $asset = $selection.Asset
    Write-MsoaUpdateLine $say 'field' 'remote version' $remoteVersion
    Write-MsoaUpdateLine $say 'field' 'asset' $asset.Name
    Write-MsoaUpdateLine $say 'field' 'asset url' $asset.Url
  }
  else {
    Write-MsoaUpdateLine $say 'field' 'release' 'unknown (a direct URL names no version)'
    $asset = @{ Name = (Get-MsoaUpdateDownloadName -Url $sourceUrl -Fallback 'package'); Url = $sourceUrl; Size = '' }
    Write-MsoaUpdateLine $say 'field' 'asset' $asset.Name
    if ($Filter) { Write-MsoaUpdateLine $say 'note' '' '--asset only chooses between the assets of a release: a direct URL is used as it is' }
  }

  # The comparison, when there is something to compare.
  if ($remoteVersion -and $currentVersion) {
    $order = Compare-MsoaVersion $remoteVersion $currentVersion
    if ($order -le 0) {
      Write-MsoaUpdateLine $say 'ok' '' ('up to date: {0}' -f $currentVersion)
      $result.Status = 'up-to-date'
      $result.To = $currentVersion
      $result.Message = ('up to date: {0}' -f $currentVersion)
      return $result
    }
    Write-MsoaUpdateLine $say 'field' 'newer' ('{0} > {1}' -f $remoteVersion, $currentVersion)
  }
  elseif (-not $currentVersion) {
    Write-MsoaUpdateLine $say 'warn' '' ('MSoA cannot read the version of {0}, so it cannot tell whether {1} is newer' -f $Target.AppPath, $(if ($remoteVersion) { 'the release' } else { 'it' }))
    Write-MsoaUpdateLine $say 'note' '' 'an .exe carries its version in a Windows version resource, an .msix in AppxManifest.xml: with neither there is nothing to compare'
    Write-MsoaUpdateLine $say 'note' '' 'nothing was downloaded, written or translated'
    $result.Status = 'failed'
    $result.Message = ('cannot read the version of {0}' -f [System.IO.Path]::GetFileName($Target.AppPath))
    return $result
  }
  else {
    Write-MsoaUpdateLine $say 'note' '' 'the version of a direct URL is not readable: the download is taken as the new package'
  }

  if ($Check) {
    Write-MsoaUpdateLine $say 'ok' '' ('newer release available: {0} (this copy is {1})' -f $remoteVersion, $currentVersion)
    Write-MsoaUpdateLine $say 'note' '' '--check: the package was not downloaded, nothing was written'
    Write-MsoaUpdateLine $say 'line' '' ''
    $updateWith = $Argument
    if (-not $updateWith) { $updateWith = $Target.Name }
    Write-MsoaUpdateLine $say 'line' '' ('  update with: msoa update {0}{1}' -f (Quote-MsoaArg $updateWith), $(if ($sourceRepo) { ' --repo ' + $sourceRepo } else { ' --url ' + $sourceUrl }))
    $result.Status = 'updated'
    $result.Message = ('newer release available: {0}' -f $remoteVersion)
    return $result
  }

  # The destination: the folder the previous translation used, else translate's
  # default. Nothing is touched until the new package has been translated.
  $destination = ''
  if ($Target.Reports.Count -gt 0 -and $Target.Reports[0].Output) {
    $output = $Target.Reports[0].Output
    if (Test-Path -LiteralPath $output -PathType Container) { $destination = $output }
    else { $destination = Split-Path -Parent $output }
  }
  if (-not $destination) { $destination = $Target.Folder }
  if (-not $destination) { $destination = $script:MsoaDefaultOutput }
  $result.Destination = $destination

  if ($DryRun) {
    Write-MsoaUpdateLine $say 'field' 'download' $asset.Url
    Write-MsoaUpdateLine $say 'field' 'destination' $destination
    if ($Target.Kind -eq 'exe') {
      Write-MsoaUpdateLine $say 'line' '' ('  would run: msoa translate "<downloaded {0}>" --output <temporary> --force' -f $asset.Name)
      Write-MsoaUpdateLine $say 'line' '' ('  then: the old copy becomes {0}.msoa-old and the new one takes its place' -f $Target.Name)
    }
    else {
      Write-MsoaUpdateLine $say 'line' '' ('  would run: msoa translate "<downloaded {0}>" --output "{1}" --force' -f $asset.Name, $destination)
      Write-MsoaUpdateLine $say 'line' '' ('  then: msoa install "<translated package>" --force, printed but not run')
    }
    Write-MsoaUpdateLine $say 'note' '' 'dry run: nothing was downloaded, written or translated'
    $result.Status = 'updated'
    $result.Message = ('would update to {0}' -f $(if ($remoteVersion) { $remoteVersion } else { 'the package at that URL' }))
    return $result
  }

  Write-MsoaUpdateLine $say 'step' '' 'download'
  $scratch = New-MsoaTempDir
  $download = Join-Path $scratch (Get-MsoaUpdateDownloadName -Url $asset.Url -Fallback $asset.Name)
  if (-not (Get-MsoaNetFetch -Uri $asset.Url -OutFile $download)) {
    Write-MsoaUpdateLine $say 'warn' '' ('could not download {0}: {1}' -f $asset.Url, $script:NET_Error)
    $result.Status = 'failed'
    $result.Message = ('could not download {0}' -f [System.IO.Path]::GetFileName($download))
    return $result
  }
  if (-not (Test-Path -LiteralPath $download -PathType Leaf)) {
    Write-MsoaUpdateLine $say 'warn' '' ('the download produced no file: {0}' -f $asset.Url)
    $result.Status = 'failed'
    $result.Message = 'the download produced no file'
    return $result
  }
  $length = (Get-Item -LiteralPath $download).Length
  if ($length -le 0) {
    Write-MsoaUpdateLine $say 'warn' '' ('the download is empty: {0}' -f $asset.Url)
    $result.Status = 'failed'
    $result.Message = 'the download is empty'
    return $result
  }
  $expected = 0
  if ($asset.Size) { [void][int]::TryParse([string]$asset.Size, [ref]$expected) }
  if ($expected -gt 0 -and $expected -ne $length) {
    Write-MsoaUpdateLine $say 'warn' '' ('the download is {0} bytes, the release says {1}: it is not the file that was published' -f $length, $expected)
    $result.Status = 'failed'
    $result.Message = ('the download is {0} bytes, the release says {1}' -f $length, $expected)
    return $result
  }
  Write-MsoaUpdateLine $say 'ok' '' ('downloaded {0} ({1} bytes)' -f [System.IO.Path]::GetFileName($download), $length)

  # A .zip asset: the package is in it. One is chosen, and the ones that do not
  # fit the app being updated are left out.
  $sourceFile = $download
  if ($download -match '(?i)\.zip$') {
    if ((Get-MsoaArchiveBackend) -eq 'none') {
      Write-MsoaUpdateLine $say 'warn' '' 'this host has no zip support: the archive a release publishes cannot be opened here'
      $result.Status = 'failed'
      $result.Message = 'this host has no zip support'
      return $result
    }
    Write-MsoaUpdateLine $say 'step' '' 'unpack'
    $unpacked = Join-Path $scratch 'unpacked'
    New-Item -ItemType Directory -Path $unpacked -Force | Out-Null
    Expand-MsoaArchiveFile -Path $download -Destination $unpacked
    $inside = @(Get-ChildItem -LiteralPath $unpacked -Recurse -ErrorAction SilentlyContinue |
        Where-Object { -not $_.PSIsContainer -and (Get-MsoaUpdateKind $_.FullName) -ne '' -and (Get-MsoaUpdateKind $_.FullName) -ne 'bundle' })
    if ($inside.Count -eq 0) {
      Write-MsoaUpdateLine $say 'warn' '' ('{0} holds no .exe, .msix or .appx' -f [System.IO.Path]::GetFileName($download))
      $result.Status = 'failed'
      $result.Message = 'the archive holds no package MSoA can translate'
      return $result
    }
    $sourceFile = $inside[0].FullName
    foreach ($candidate in $inside) {
      if ((Get-MsoaUpdateKind $candidate.FullName) -eq $Target.Kind) { $sourceFile = $candidate.FullName; break }
    }
    if ($inside.Count -gt 1) {
      Write-MsoaUpdateLine $say 'note' '' ('the archive holds {0} packages: using {1}' -f $inside.Count, [System.IO.Path]::GetFileName($sourceFile))
    }
    Write-MsoaUpdateLine $say 'field' 'package' $sourceFile
  }

  $downloadedKind = Get-MsoaUpdateKind $sourceFile
  if ($downloadedKind -ne $Target.Kind) {
    Write-MsoaUpdateLine $say 'warn' '' ('that is a {0} and {1} is a {2}: MSoA will not put one in place of the other' -f $(if ($downloadedKind) { $downloadedKind } else { 'file MSoA cannot classify' }), $Target.AppPath, $Target.Kind)
    Write-MsoaUpdateLine $say 'note' '' 'name the package you mean with --asset, or install it yourself with msoa install'
    $result.Status = 'failed'
    $result.Message = ('the release publishes a {0}, this app is a {1}' -f $downloadedKind, $Target.Kind)
    return $result
  }

  $originArguments = @()
  if ($sourceRepo) { $originArguments = @('--repo', $sourceRepo) }
  elseif ($sourceUrl -and $originKind -eq 'report') { $originArguments = @('--url', $sourceUrl) }

  if ($Target.Kind -eq 'exe') {
    # Translate into a scratch folder first: the copy in production is replaced
    # only by something that already translated successfully.
    Write-MsoaUpdateLine $say 'step' '' 'translate'
    $staging = Join-Path $scratch 'staging'
    # A release often names its file after the version (MyApp-2.0.0.exe) while the
    # copy in production is MyApp.exe. Translating under the name already in use
    # makes the new folder and its launcher map onto the ones that are there.
    $translateSource = $sourceFile
    if ([System.IO.Path]::GetFileName($sourceFile) -ne [System.IO.Path]::GetFileName($Target.AppPath)) {
      $translateSource = Join-Path $scratch ([System.IO.Path]::GetFileName($Target.AppPath))
      Copy-MsoaFile -From $sourceFile -To $translateSource
    }
    $translateArguments = @('translate', $translateSource, '--output', $staging, '--force')
    foreach ($extra in $originArguments) { $translateArguments += $extra }
    $reportsBefore = @(Get-MsoaUpdateReports | ForEach-Object { $_.Path })
    $translated = Invoke-MsoaUpdateTranslate -Arguments $translateArguments -Silent:(-not $say)
    if ($translated.Code -ne 0) {
      Write-MsoaUpdateLine $say 'warn' '' ('the new package did not translate (exit {0}): {1} is still in place' -f $translated.Code, $Target.AppPath)
      $result.Status = 'failed'
      $result.Message = ('the new package did not translate (exit {0})' -f $translated.Code)
      return $result
    }
    $produced = @(Get-ChildItem -LiteralPath $staging -ErrorAction SilentlyContinue | Where-Object { $_.PSIsContainer })
    if ($produced.Count -eq 0) {
      Write-MsoaUpdateLine $say 'warn' '' ('the translation wrote no folder in {0}' -f $staging)
      $result.Status = 'failed'
      $result.Message = 'the translation wrote no folder'
      return $result
    }
    $newFolder = $produced[0].FullName

    if (-not (Test-Path -LiteralPath $destination -PathType Container)) {
      New-Item -ItemType Directory -Path $destination -Force | Out-Null
    }
    $oldCopy = Join-Path $destination ($Target.Name + '.msoa-old')
    if (Test-Path -LiteralPath $Target.AppPath -PathType Leaf) {
      Copy-MsoaFile -From $Target.AppPath -To $oldCopy
      Write-MsoaUpdateLine $say 'ok' '' ('the previous copy is kept as {0}' -f [System.IO.Path]::GetFileName($oldCopy))
    }
    foreach ($file in @(Get-ChildItem -LiteralPath $newFolder -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer })) {
      $to = Join-Path $destination $file.Name
      if ($file.FullName -ne $to) { Copy-MsoaFile -From $file.FullName -To $to }
    }
    # The scratch translation is not the one in use any more, so neither its
    # folder nor the report it wrote stays: a second entry for the same app would
    # make a later `msoa update <name>` ambiguous (and `msoa update-all` would
    # walk a copy that is gone). The report is found by the file it names and by
    # having appeared during this call, not by a prefix of $staging: on Windows
    # the same folder comes back spelled two ways (C:\Users\RUNNER~1\... here,
    # C:\Users\runneradmin\... from the child), and the prefix test misses it.
    $leaf = [System.IO.Path]::GetFileName($translateSource)
    foreach ($record in @(Get-MsoaUpdateReports)) {
      if ($reportsBefore -contains $record.Path) { continue }
      if (-not $record.Input) { continue }
      if ([System.IO.Path]::GetFileName($record.Input) -ne $leaf) { continue }
      Remove-Item -LiteralPath $record.Path -Force -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
    Write-MsoaUpdateLine $say 'ok' '' ('the new copy is in {0}' -f $destination)
    Write-MsoaUpdateLine $say 'line' '' ''
    Write-MsoaUpdateLine $say 'line' '' ('  run it with: msoa run {0}' -f (Quote-MsoaArg (Join-Path $destination ([System.IO.Path]::GetFileName($Target.AppPath)))))
    Write-MsoaUpdateLine $say 'note' '' ('to go back, copy {0} over the new file' -f [System.IO.Path]::GetFileName($oldCopy))
    $result.Status = 'updated'
    $result.Message = ('the new copy is in {0}' -f $destination)
    return $result
  }

  # A package: translate it, then hand it back. Registering a modified package
  # needs developer mode or a certificate of your own, which is the user's call.
  Write-MsoaUpdateLine $say 'step' '' 'translate'
  $packageInfo = Get-MsoaMsixInfo -Path $sourceFile
  if ($packageInfo.Error) {
    Write-MsoaUpdateLine $say 'warn' '' ('the downloaded package is not readable: {0}' -f $packageInfo.Error)
    $result.Status = 'failed'
    $result.Message = 'the downloaded package is not readable'
    return $result
  }
  $translateArguments = @('translate', $sourceFile, '--output', $destination, '--force')
  foreach ($extra in $originArguments) { $translateArguments += $extra }
  $translated = Invoke-MsoaUpdateTranslate -Arguments $translateArguments -Silent:(-not $say)
  if ($translated.Code -ne 0) {
    Write-MsoaUpdateLine $say 'warn' '' ('the new package did not translate (exit {0}): nothing was registered or replaced' -f $translated.Code)
    $result.Status = 'failed'
    $result.Message = ('the new package did not translate (exit {0})' -f $translated.Code)
    return $result
  }
  $safeName = ($packageInfo.Name -replace '[^A-Za-z0-9._-]', '_')
  $folder = Join-Path $destination ('{0}_{1}_msoa' -f $safeName, $packageInfo.Version)
  $packed = $folder + '.msix'
  $handover = $folder
  if (Test-Path -LiteralPath $packed -PathType Leaf) { $handover = $packed }
  $result.Handover = $handover

  Write-MsoaUpdateLine $say 'ok' '' ('the translated package is in {0}' -f $handover)
  Write-MsoaUpdateLine $say 'line' '' ''
  Write-MsoaUpdateLine $say 'line' '' '  nothing was registered: a modified package needs developer mode or a certificate you own'
  Write-MsoaUpdateLine $say 'line' '' ('  install it with: msoa install "{0}" --force' -f $handover)
  $result.Status = 'updated'
  $result.Message = ('the translated package is in {0}' -f $handover)
  return $result
}

# ---------------------------------------------------------------------------
# commands
# ---------------------------------------------------------------------------

function Invoke-MsoaUpdate {
  param([string[]]$Arguments = @())

  $parsed = Get-MsoaParseOptions -Arguments $Arguments -ValueOptions @('--repo', '--url', '--asset') `
    -FlagOptions @('--check', '--dry-run', '-n')
  if ($parsed.Positional.Count -eq 0) {
    Stop-Msoa 'usage: msoa update <app|name> [--check] [--repo owner/name] [--url <url>] [--asset <text>] [--dry-run]'
  }
  if ($parsed.Positional.Count -gt 1) {
    Stop-Msoa ('update takes one app (got: {0})' -f ($parsed.Positional -join ' '))
  }

  $check = Test-MsoaOption $parsed.Options '--check'
  $dryRun = (Test-MsoaOption $parsed.Options '--dry-run') -or (Test-MsoaOption $parsed.Options '-n')
  $repoOption = Get-MsoaOption $parsed.Options '--repo'
  $urlOption = Get-MsoaOption $parsed.Options '--url'
  $filter = Get-MsoaOption $parsed.Options '--asset'

  $target = Resolve-MsoaUpdateTarget -Argument $parsed.Positional[0]
  if (-not $target.Ok) {
    Write-MsoaHeading 'MSoA update'
    Write-MsoaWarn $target.Message
    foreach ($candidate in $target.Candidates) { Write-MsoaLine ('  - {0}' -f $candidate) }
    return 1
  }

  Write-MsoaHeading 'MSoA update'
  Write-MsoaField 'app' $target.AppPath

  $result = Invoke-MsoaUpdateOne -Target $target -Repo $repoOption -Url $urlOption -Filter $filter `
    -Check:$check -DryRun:$dryRun -Echo -Argument $parsed.Positional[0]
  if ($result.Status -eq 'failed') { return 1 }
  return 0
}

# Format-MsoaUpdateRow — one line per app in update-all's table.
function Format-MsoaUpdateRow {
  param($Result = $null)

  $name = [string]$Result.Name
  if ($name.Length -gt 26) { $name = $name.Substring(0, 26) }
  $from = [string]$Result.From
  $to = [string]$Result.To
  if (-not $from) { $from = '-' }
  if (-not $to) { $to = '-' }
  $label = [string]$Result.Status
  if ($label -eq 'no-origin') { $label = 'no origin' }
  return ('  {0,-26}  {1} -> {2}  ({3})' -f $name, $from, $to, $label)
}

function Invoke-MsoaUpdateAll {
  param([string[]]$Arguments = @())

  $parsed = Get-MsoaParseOptions -Arguments $Arguments -FlagOptions @('--check', '--dry-run', '-n')
  if ($parsed.Positional.Count -gt 0) {
    Stop-Msoa ('update-all walks every translation msoa history lists: it takes no app (got: {0})' -f ($parsed.Positional -join ' '))
  }
  $check = Test-MsoaOption $parsed.Options '--check'
  $dryRun = (Test-MsoaOption $parsed.Options '--dry-run') -or (Test-MsoaOption $parsed.Options '-n')

  Write-MsoaHeading 'MSoA update-all'

  # The registry on this side is the report list `msoa history` reads: one entry
  # per translated app, the newest report for each.
  $registry = @(Get-MsoaUpdateRegistry)
  if ($registry.Count -eq 0) {
    Write-MsoaNote 'no translation is recorded yet'
    Write-MsoaNote 'record one with: msoa translate <file> --repo owner/name (or --url <url>)'
    return 0
  }
  Write-MsoaField 'apps' ([string]$registry.Count)
  if ($check) { Write-MsoaNote 'check only: nothing is downloaded, written or translated' }
  elseif ($dryRun) { Write-MsoaNote 'dry run: nothing is downloaded, written or translated' }

  $results = @()
  $noOrigin = @()
  foreach ($report in $registry) {
    $copy = $report.Output
    if (-not $copy) { $copy = $report.Input }
    $name = ''
    if ($copy) { $name = [System.IO.Path]::GetFileNameWithoutExtension($copy) }

    $result = $null
    if (-not $report.Origin) {
      $noOrigin += $name
      $result = New-MsoaUpdateResult -Name $name -Status 'no-origin' -Message 'no origin recorded'
    }
    elseif (-not $copy -or -not (Test-Path -LiteralPath $copy)) {
      $result = New-MsoaUpdateResult -Name $name -Status 'skipped' -Message 'copy is gone'
    }
    else {
      $target = New-MsoaUpdateTarget -Path $copy
      if (-not $target.Ok) {
        $result = New-MsoaUpdateResult -Name $name -Status 'failed' -Message $target.Message
      }
      else {
        $target.Origin = $report.Origin
        $target.Reports = @($report)
        $result = Invoke-MsoaUpdateOne -Target $target -Check:$check -DryRun:$dryRun -Argument $name
      }
    }

    $results += $result
    if (-not $check -and -not $dryRun) {
      Write-MsoaLine ''
      Write-MsoaLine (Format-MsoaUpdateRow -Result $result)
      if ($result.Message) { Write-MsoaLine ('  {0}' -f $result.Message) }
    }
  }

  if ($check -or $dryRun) {
    Write-MsoaLine ''
    Write-MsoaLine ('  {0,-26}  {1}' -f 'app', 'now -> remote')
    foreach ($result in $results) {
      Write-MsoaLine (Format-MsoaUpdateRow -Result $result)
    }
    if ($dryRun) {
      foreach ($result in $results) {
        if ($result.Status -ne 'updated') { continue }
        if ($result.Destination) { Write-MsoaLine ('    would write to {0}' -f $result.Destination) }
        if ($result.Handover) { Write-MsoaLine ('    would hand back {0}' -f $result.Handover) }
      }
    }
  }

  $updated = 0
  $upToDate = 0
  $failed = 0
  $skipped = 0
  $failedNames = @()
  foreach ($result in $results) {
    if ($result.Status -eq 'updated') { $updated++ }
    elseif ($result.Status -eq 'up-to-date') { $upToDate++ }
    elseif ($result.Status -eq 'failed') { $failed++; $failedNames += $result.Name }
    elseif ($result.Status -eq 'skipped') { $skipped++ }
  }

  Write-MsoaLine ''
  Write-MsoaStep 'summary'
  Write-MsoaLine ('  updated {0}, up-to-date {1}, failed {2}, skipped {3}, no origin {4}' -f $updated, $upToDate, $failed, $skipped, $noOrigin.Count)
  if ($failed -gt 0) {
    Write-MsoaWarn ('{0} app{1} could not be updated: {2}' -f $failed, $(if ($failed -eq 1) { '' } else { 's' }), ($failedNames -join ', '))
    Write-MsoaNote 'run msoa update <name> on one of them to see the whole report'
  }
  if ($skipped -gt 0) {
    Write-MsoaNote ('{0} report{1} {2} a copy that is gone: nothing to update there' -f $skipped, $(if ($skipped -eq 1) { '' } else { 's' }), $(if ($skipped -eq 1) { 'names' } else { 'name' }))
  }
  if ($noOrigin.Count -gt 0) {
    Write-MsoaLine ('  {0} {1} no recorded origin, so MSoA does not know where to look: give it one with' -f ($noOrigin -join ', '), $(if ($noOrigin.Count -eq 1) { 'has' } else { 'have' }))
    Write-MsoaLine '    msoa translate <file> --repo owner/name    (or --url <url>)'
  }

  if ($failed -gt 0) { return 1 }
  return 0
}
