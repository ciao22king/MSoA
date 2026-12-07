# MSoA for Windows — msoa update.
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
# Nothing is installed silently. An .exe is swapped in only after the new
# translation succeeded, the old copy is kept as <name>.msoa-old, and an MSIX is
# translated and then handed back: registering a modified package needs
# developer mode or a certificate of your own, which is not something a command
# should do behind your back.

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

# Resolve-MsoaUpdateTarget — the app this run is about, from a path or a name
# found in the reports. Returns Ok = $false with a message when it cannot be one.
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
    $kind = Get-MsoaUpdateKind $path
    if ($kind -eq 'bundle') {
      $result.Message = 'a bundle has several packages inside: unpack it and name the package you want'
      return $result
    }
    if (-not $kind) {
      $result.Message = ('{0} is not something MSoA updates: .exe, .msix, .appx or a folder' -f $path)
      return $result
    }
    $result.Ok = $true
    $result.Kind = $kind
    $result.AppPath = $path
    $result.Folder = Split-Path -Parent $path
    $result.Name = [System.IO.Path]::GetFileNameWithoutExtension($path)
    return $result
  }

  # Not a path: an app already translated, looked up by the name of its input.
  if ($Argument -match '[\\/]' -or $Argument -match '(?i)\.(exe|msix|appx|msixbundle)$') {
    $result.Message = ('no such file: {0}' -f $Argument)
    return $result
  }
  $reports = @(Get-MsoaUpdateReports)
  $matches = @()
  $seen = @()
  foreach ($report in $reports) {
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
  $appPath = $report.Output
  if (-not $appPath) {
    $result.Message = ('the report for {0} does not say where the copy went: name a path instead' -f $Argument)
    return $result
  }
  if (-not (Test-Path -LiteralPath $appPath)) {
    $result.Message = ('the copy of {0} MSoA translated is gone: {1}' -f $Argument, $appPath)
    return $result
  }
  $kind = 'exe'
  if (Test-Path -LiteralPath $appPath -PathType Container) {
    $manifest = Join-Path $appPath 'AppxManifest.xml'
    if (Test-Path -LiteralPath $manifest -PathType Leaf) {
      $kind = 'msix'
    }
    else {
      $result.Message = ('{0} is a folder without a package manifest in it: name the file you mean' -f $appPath)
      return $result
    }
  }
  else {
    $kind = Get-MsoaUpdateKind $appPath
    if (-not $kind) {
      $result.Message = ('{0} is not something MSoA updates' -f $appPath)
      return $result
    }
  }

  $result.Ok = $true
  $result.Kind = $kind
  $result.AppPath = $appPath
  if (Test-Path -LiteralPath $appPath -PathType Container) {
    $result.Folder = $appPath
  }
  else {
    $result.Folder = Split-Path -Parent $appPath
  }
  $result.Name = [System.IO.Path]::GetFileNameWithoutExtension($appPath)
  $result.Origin = $report.Origin
  $result.Reports = @($matches)
  return $result
}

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
# The machine's own architecture is preferred when a name says one, an
# .msix/.appx is preferred over a .zip, and otherwise the first one is taken.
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

# Invoke-MsoaUpdateTranslate — translate in a child shell, so a failure inside
# translate cannot take this command's process down with it and can be reported.
function Invoke-MsoaUpdateTranslate {
  param([string[]]$Arguments = @())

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
    # Out-Host: the child's report belongs on the screen, not folded into this
    # function's return value.
    & $shell -NoProfile -ExecutionPolicy Bypass -File $entry @Arguments | Out-Host
    $code = $LASTEXITCODE
  }
  finally {
    $ErrorActionPreference = $previous
  }
  return @{ Code = $code; Error = '' }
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

  # Where the new package comes from: what the user says, then what the report
  # remembers, then nothing — and nothing is not a guess.
  $sourceRepo = $repoOption
  $sourceUrl = $urlOption
  $originKind = ''
  if (-not $sourceRepo -and -not $sourceUrl) {
    $recordedRepo = Get-MsoaOriginRepo $target.Origin
    $recordedUrl = Get-MsoaOriginUrl $target.Origin
    if ($recordedRepo) { $sourceRepo = $recordedRepo; $originKind = 'report' }
    elseif ($recordedUrl) { $sourceUrl = $recordedUrl; $originKind = 'report' }
  }
  if (-not $sourceRepo -and -not $sourceUrl) {
    Write-MsoaField 'source' 'none recorded'
    Write-MsoaWarn 'Windows apps do not publish an update feed: MSoA does not know where this one is downloaded from'
    Write-MsoaNote 'name it: msoa update <app> --repo owner/name   (a GitHub release)'
    Write-MsoaNote 'or:     msoa update <app> --url <url>        (one file you point at)'
    Write-MsoaNote 'or download it yourself and run: msoa install <file>'
    return 1
  }
  if ($sourceRepo) {
    Write-MsoaField 'source' ('repo ' + $sourceRepo)
    if ($originKind -eq 'report') { Write-MsoaNote 'from the origin the translation recorded' }
  }
  else {
    Write-MsoaField 'source' ('url ' + $sourceUrl)
    if ($originKind -eq 'report') { Write-MsoaNote 'from the origin the translation recorded' }
  }

  $currentVersion = Get-MsoaAppVersion -Path $target.AppPath -Kind $target.Kind
  if ($currentVersion) { Write-MsoaField 'current version' $currentVersion }
  else { Write-MsoaField 'current version' 'unknown' }

  $remoteVersion = ''
  $remoteLabel = ''
  $asset = $null
  if ($sourceRepo) {
    $release = Read-MsoaReleaseInfo -Repo $sourceRepo
    if ($release.Error) {
      Write-MsoaWarn $release.Error
      return 1
    }
    $remoteVersion = $release.Version
    $remoteLabel = $release.Label
    if ($remoteLabel -and $remoteLabel -ne $release.Tag) {
      Write-MsoaField 'release' ('{0} ({1})' -f $release.Tag, $remoteLabel)
    }
    else {
      Write-MsoaField 'release' $release.Tag
    }
    if (-not $remoteVersion) {
      Write-MsoaWarn 'the release has no version tag MSoA can read: nothing to compare'
      return 1
    }
    $selection = Select-MsoaUpdateAsset -Assets $release.Assets -Filter $filter -Arch ([string](Get-MsoaHostArch)) -Kind $target.Kind
    if (-not $selection.Asset) {
      if ($release.Assets.Count -eq 0) {
        Write-MsoaWarn ('the release {0} publishes no asset' -f $release.Tag)
        return 1
      }
      Write-MsoaWarn 'no asset of that release is a package MSoA can use'
      if ($filter) { Write-MsoaNote ('--asset {0} ruled out everything else' -f $filter) }
      foreach ($name in $selection.Seen) {
        $mark = ''
        if ($filter -and $name.IndexOf($filter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $mark = ' (matched --asset)' }
        Write-MsoaLine ('  - {0}{1}' -f $name, $mark)
      }
      Write-MsoaNote 'assets MSoA can use end in .exe, .msix, .msixbundle, .appx or .zip'
      return 1
    }
    $asset = $selection.Asset
    Write-MsoaField 'remote version' $remoteVersion
    Write-MsoaField 'asset' $asset.Name
    Write-MsoaField 'asset url' $asset.Url
  }
  else {
    Write-MsoaField 'release' 'unknown (a direct URL names no version)'
    $asset = @{ Name = (Get-MsoaUpdateDownloadName -Url $sourceUrl -Fallback 'package'); Url = $sourceUrl; Size = '' }
    Write-MsoaField 'asset' $asset.Name
    if ($filter) { Write-MsoaNote '--asset only chooses between the assets of a release: a direct URL is used as it is' }
  }

  # The comparison, when there is something to compare.
  $isNewer = $true
  if ($remoteVersion -and $currentVersion) {
    $order = Compare-MsoaVersion $remoteVersion $currentVersion
    if ($order -le 0) {
      Write-MsoaOk ('up to date: {0}' -f $currentVersion)
      return 0
    }
    Write-MsoaField 'newer' ('{0} > {1}' -f $remoteVersion, $currentVersion)
  }
  elseif (-not $currentVersion) {
    Write-MsoaWarn ('MSoA cannot read the version of {0}, so it cannot tell whether {1} is newer' -f $target.AppPath, $(if ($remoteVersion) { 'the release' } else { 'it' }))
    Write-MsoaNote 'an .exe carries its version in a Windows version resource, an .msix in AppxManifest.xml: with neither there is nothing to compare'
    Write-MsoaNote 'nothing was downloaded, written or translated'
    return 1
  }
  else {
    Write-MsoaNote 'the version of a direct URL is not readable: the download is taken as the new package'
  }

  if ($check) {
    Write-MsoaOk ('newer release available: {0} (this copy is {1})' -f $remoteVersion, $currentVersion)
    Write-MsoaNote '--check: the package was not downloaded, nothing was written'
    Write-MsoaLine ''
    Write-MsoaLine ('  update with: msoa update {0}{1}' -f (Quote-MsoaArg $parsed.Positional[0]), $(if ($sourceRepo) { ' --repo ' + $sourceRepo } else { ' --url ' + $sourceUrl }))
    return 0
  }

  # The destination: the folder the previous translation used, else translate's
  # default. Nothing is touched until the new package has been translated.
  $destination = ''
  if ($target.Reports.Count -gt 0 -and $target.Reports[0].Output) {
    $output = $target.Reports[0].Output
    if (Test-Path -LiteralPath $output -PathType Container) { $destination = $output }
    else { $destination = Split-Path -Parent $output }
  }
  if (-not $destination) { $destination = $target.Folder }
  if (-not $destination) { $destination = $script:MsoaDefaultOutput }

  if ($dryRun) {
    Write-MsoaField 'download' $asset.Url
    Write-MsoaField 'destination' $destination
    if ($target.Kind -eq 'exe') {
      Write-MsoaLine ('  would run: msoa translate "<downloaded {0}>" --output <temporary> --force' -f $asset.Name)
      Write-MsoaLine ('  then: the old copy becomes {0}.msoa-old and the new one takes its place' -f $target.Name)
    }
    else {
      Write-MsoaLine ('  would run: msoa translate "<downloaded {0}>" --output "{1}" --force' -f $asset.Name, $destination)
      Write-MsoaLine ('  then: msoa install "<translated package>" --force, printed but not run')
    }
    Write-MsoaNote 'dry run: nothing was downloaded, written or translated'
    return 0
  }

  Write-MsoaStep 'download'
  $scratch = New-MsoaTempDir
  $download = Join-Path $scratch (Get-MsoaUpdateDownloadName -Url $asset.Url -Fallback $asset.Name)
  if (-not (Get-MsoaNetFetch -Uri $asset.Url -OutFile $download)) {
    Write-MsoaWarn ('could not download {0}: {1}' -f $asset.Url, $script:NET_Error)
    return 1
  }
  if (-not (Test-Path -LiteralPath $download -PathType Leaf)) {
    Write-MsoaWarn ('the download produced no file: {0}' -f $asset.Url)
    return 1
  }
  $length = (Get-Item -LiteralPath $download).Length
  if ($length -le 0) {
    Write-MsoaWarn ('the download is empty: {0}' -f $asset.Url)
    return 1
  }
  $expected = 0
  if ($asset.Size) { [void][int]::TryParse([string]$asset.Size, [ref]$expected) }
  if ($expected -gt 0 -and $expected -ne $length) {
    Write-MsoaWarn ('the download is {0} bytes, the release says {1}: it is not the file that was published' -f $length, $expected)
    return 1
  }
  Write-MsoaOk ('downloaded {0} ({1} bytes)' -f [System.IO.Path]::GetFileName($download), $length)

  # A .zip asset: the package is in it. One is chosen, and the ones that do not
  # fit the app being updated are left out.
  $sourceFile = $download
  if ($download -match '(?i)\.zip$') {
    Write-MsoaStep 'unpack'
    $unpacked = Join-Path $scratch 'unpacked'
    New-Item -ItemType Directory -Path $unpacked -Force | Out-Null
    Expand-MsoaArchiveFile -Path $download -Destination $unpacked
    $inside = @(Get-ChildItem -LiteralPath $unpacked -Recurse -ErrorAction SilentlyContinue |
        Where-Object { -not $_.PSIsContainer -and (Get-MsoaUpdateKind $_.FullName) -ne '' -and (Get-MsoaUpdateKind $_.FullName) -ne 'bundle' })
    if ($inside.Count -eq 0) {
      Write-MsoaWarn ('{0} holds no .exe, .msix or .appx' -f [System.IO.Path]::GetFileName($download))
      return 1
    }
    $sourceFile = $inside[0].FullName
    foreach ($candidate in $inside) {
      if ((Get-MsoaUpdateKind $candidate.FullName) -eq $target.Kind) { $sourceFile = $candidate.FullName; break }
    }
    if ($inside.Count -gt 1) {
      Write-MsoaNote ('the archive holds {0} packages: using {1}' -f $inside.Count, [System.IO.Path]::GetFileName($sourceFile))
    }
    Write-MsoaField 'package' $sourceFile
  }

  $downloadedKind = Get-MsoaUpdateKind $sourceFile
  if ($downloadedKind -ne $target.Kind) {
    Write-MsoaWarn ('that is a {0} and {1} is a {2}: MSoA will not put one in place of the other' -f $(if ($downloadedKind) { $downloadedKind } else { 'file MSoA cannot classify' }), $target.AppPath, $target.Kind)
    Write-MsoaNote 'name the package you mean with --asset, or install it yourself with msoa install'
    return 1
  }

  $originArguments = @()
  if ($sourceRepo) { $originArguments = @('--repo', $sourceRepo) }
  elseif ($sourceUrl -and $originKind -eq 'report') { $originArguments = @('--url', $sourceUrl) }

  if ($target.Kind -eq 'exe') {
    # Translate into a scratch folder first: the copy in production is replaced
    # only by something that already translated successfully.
    Write-MsoaStep 'translate'
    $staging = Join-Path $scratch 'staging'
    # A release often names its file after the version (MyApp-2.0.0.exe) while the
    # copy in production is MyApp.exe. Translating under the name already in use
    # makes the new folder and its launcher map onto the ones that are there.
    $translateSource = $sourceFile
    if ([System.IO.Path]::GetFileName($sourceFile) -ne [System.IO.Path]::GetFileName($target.AppPath)) {
      $translateSource = Join-Path $scratch ([System.IO.Path]::GetFileName($target.AppPath))
      Copy-MsoaFile -From $sourceFile -To $translateSource
    }
    $translateArguments = @('translate', $translateSource, '--output', $staging, '--force')
    foreach ($extra in $originArguments) { $translateArguments += $extra }
    $translated = Invoke-MsoaUpdateTranslate -Arguments $translateArguments
    if ($translated.Code -ne 0) {
      Write-MsoaWarn ('the new package did not translate (exit {0}): {1} is still in place' -f $translated.Code, $target.AppPath)
      return 1
    }
    $produced = @(Get-ChildItem -LiteralPath $staging -ErrorAction SilentlyContinue | Where-Object { $_.PSIsContainer })
    if ($produced.Count -eq 0) {
      Write-MsoaWarn ('the translation wrote no folder in {0}' -f $staging)
      return 1
    }
    $newFolder = $produced[0].FullName

    if (-not (Test-Path -LiteralPath $destination -PathType Container)) {
      New-Item -ItemType Directory -Path $destination -Force | Out-Null
    }
    $oldCopy = Join-Path $destination ($target.Name + '.msoa-old')
    if (Test-Path -LiteralPath $target.AppPath -PathType Leaf) {
      Copy-MsoaFile -From $target.AppPath -To $oldCopy
      Write-MsoaOk ('the previous copy is kept as {0}' -f [System.IO.Path]::GetFileName($oldCopy))
    }
    foreach ($file in @(Get-ChildItem -LiteralPath $newFolder -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer })) {
      $to = Join-Path $destination $file.Name
      if ($file.FullName -ne $to) { Copy-MsoaFile -From $file.FullName -To $to }
    }
    # The scratch translation is not the one in use any more, so neither its
    # folder nor the report it wrote stays: a second entry for the same app would
    # make a later `msoa update <name>` ambiguous.
    foreach ($record in @(Get-MsoaUpdateReports)) {
      if (-not $record.Input -or $record.Input -ne $translateSource) { continue }
      if (-not $record.Output) { continue }
      if ($record.Output.IndexOf($staging, [System.StringComparison]::OrdinalIgnoreCase) -ne 0) { continue }
      Remove-Item -LiteralPath $record.Path -Force -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
    Write-MsoaOk ('the new copy is in {0}' -f $destination)
    Write-MsoaLine ''
    Write-MsoaLine ('  run it with: msoa run {0}' -f (Quote-MsoaArg (Join-Path $destination ([System.IO.Path]::GetFileName($target.AppPath)))))
    Write-MsoaNote ('to go back, copy {0} over the new file' -f [System.IO.Path]::GetFileName($oldCopy))
    return 0
  }

  # A package: translate it, then hand it back. Registering a modified package
  # needs developer mode or a certificate of your own, which is the user's call.
  Write-MsoaStep 'translate'
  $packageInfo = Get-MsoaMsixInfo -Path $sourceFile
  if ($packageInfo.Error) {
    Write-MsoaWarn ('the downloaded package is not readable: {0}' -f $packageInfo.Error)
    return 1
  }
  $translateArguments = @('translate', $sourceFile, '--output', $destination, '--force')
  foreach ($extra in $originArguments) { $translateArguments += $extra }
  $translated = Invoke-MsoaUpdateTranslate -Arguments $translateArguments
  if ($translated.Code -ne 0) {
    Write-MsoaWarn ('the new package did not translate (exit {0}): nothing was registered or replaced' -f $translated.Code)
    return 1
  }
  $safeName = ($packageInfo.Name -replace '[^A-Za-z0-9._-]', '_')
  $folder = Join-Path $destination ('{0}_{1}_msoa' -f $safeName, $packageInfo.Version)
  $packed = $folder + '.msix'
  $handover = $folder
  if (Test-Path -LiteralPath $packed -PathType Leaf) { $handover = $packed }

  Write-MsoaOk ('the translated package is in {0}' -f $handover)
  Write-MsoaLine ''
  Write-MsoaLine '  nothing was registered: a modified package needs developer mode or a certificate you own'
  Write-MsoaLine ('  install it with: msoa install "{0}" --force' -f $handover)
  return 0
}
