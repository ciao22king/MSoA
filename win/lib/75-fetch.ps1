# MSoA for Windows — satisfying missing library dependencies.
#
# The macOS side of MSoA already does this (lib/msoa/50-translate.sh): when an
# imported library is missing it is taken from a copy that is already on this
# machine, or fetched from an open-source project's release, and only then is
# the app told about it. This file is the Windows half of that promise.
#
# Nothing here installs anything system-wide: a library is copied next to the
# translated .exe, where the Windows loader looks first, exactly like a library
# the user put there by hand.

# Get-MsoaLibraryPackDir — where a found or fetched library is kept.
function Get-MsoaLibraryPackDir {
  if ($env:MSOA_LIBRARY_PACK) { return (Resolve-MsoaPath $env:MSOA_LIBRARY_PACK) }
  return (Join-Path $script:MsoaStateDir 'frameworks')
}

# Get-MsoaLibraryRoots — directories that may hold a compatible build already.
function Get-MsoaLibraryRoots {
  $roots = New-Object System.Collections.ArrayList
  if ($env:MSOA_LIBRARY_PATH) {
    foreach ($part in ($env:MSOA_LIBRARY_PATH -split ';')) {
      if ($part) { [void]$roots.Add((Resolve-MsoaPath $part)) }
    }
  }
  [void]$roots.Add((Get-MsoaLibraryPackDir))
  return , $roots
}

# Find-MsoaLibrary — the first copy of <Name> in a root, or an empty string.
function Find-MsoaLibrary {
  param([string]$Name = '')

  if (-not $Name) { return '' }
  foreach ($root in (Get-MsoaLibraryRoots)) {
    if (-not $root) { continue }
    if (-not (Test-Path -LiteralPath $root)) { continue }
    $hit = Get-ChildItem -LiteralPath $root -Filter $Name -Recurse -ErrorAction SilentlyContinue |
      Where-Object { -not $_.PSIsContainer } |
      Select-Object -First 1
    if ($hit) { return $hit.FullName }
  }
  return ''
}

# Test-MsoaLibraryArch — the payload has a slice this Windows can load.
# A wrong-architecture DLL is worse than no DLL: it fails at load time with a
# message about the app rather than about the library.
function Test-MsoaLibraryArch {
  param([string]$Path = '')

  if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $false }
  $info = Read-MsoaPeInfo -Path $Path
  if (-not $info -or -not $info.Valid) { return $false }
  $hostArch = [string](Get-MsoaHostArch)
  if (-not $hostArch) { return $true }
  $machine = [string]$info.MachineName
  if ($machine -eq 'x64' -and $hostArch -match 'x64|amd64') { return $true }
  if ($machine -eq 'x86' -and $hostArch -match 'x86') { return $true }
  if ($machine -eq 'arm64' -and $hostArch -match 'arm64') { return $true }
  return $false
}

# Read-MsoaLibraryRelease — the assets of one repository's newest release.
function Read-MsoaLibraryRelease {
  param([string]$Repository = '')

  if (-not $Repository) { return @() }
  $temp = New-MsoaTempDir
  $json = Join-Path $temp 'release.json'
  $uri = 'https://api.github.com/repos/{0}/releases/latest' -f $Repository
  if (-not (Get-MsoaNetFetch -Uri $uri -OutFile $json)) { return @() }
  $text = [System.IO.File]::ReadAllText($json)
  $document = ConvertFrom-MsoaJson -Text $text
  $assets = Get-MsoaJsonProperty -Data $document -Name 'assets'
  $urls = New-Object System.Collections.ArrayList
  foreach ($asset in @($assets)) {
    $url = [string](Get-MsoaJsonProperty -Data $asset -Name 'browser_download_url')
    if ($url) { [void]$urls.Add($url) }
  }
  return , $urls
}

# Invoke-MsoaLibraryFetch — look for a build of <Name> in open-source releases.
#
# GitHub is where open-source projects publish ready-made Windows builds, so a
# repository search plus its newest release is the shortest path to a real
# library. Only https downloads with a library or archive extension are tried,
# and every candidate is checked for this machine's architecture before it is
# copied anywhere. When nothing works, the repositories that were found are
# written to RepositoryList so the caller can offer them as the way in.
function Invoke-MsoaLibraryFetch {
  param(
    [string]$Name = '',
    [string]$Destination = '',
    [string]$RepositoryList = ''
  )

  if (-not $Name -or -not $Destination) { return $false }
  if (Test-MsoaNetOffline) { return $false }
  $stem = [System.IO.Path]::GetFileNameWithoutExtension($Name)
  if (-not $stem -or $stem -notmatch '^[A-Za-z0-9_.-]+$') { return $false }
  $temp = New-MsoaTempDir
  $index = Join-Path $temp 'repos.json'
  $search = 'https://api.github.com/search/repositories?q={0}+in:name&sort=stars&per_page=3' -f $stem
  if (-not (Get-MsoaNetFetch -Uri $search -OutFile $index)) { return $false }
  $document = ConvertFrom-MsoaJson -Text ([System.IO.File]::ReadAllText($index))
  $items = Get-MsoaJsonProperty -Data $document -Name 'items'

  foreach ($item in @($items)) {
    $full = [string](Get-MsoaJsonProperty -Data $item -Name 'full_name')
    $page = [string](Get-MsoaJsonProperty -Data $item -Name 'html_url')
    if ($RepositoryList -and $full -and $page) {
      Add-Content -LiteralPath $RepositoryList -Value ($full + "`t" + $page) -Encoding ASCII -ErrorAction SilentlyContinue
    }
    if (-not $full) { continue }
    foreach ($url in (Read-MsoaLibraryRelease -Repository $full)) {
      if ($url -notmatch '^https://') { continue }
      if ($url -notmatch '\.(dll|zip|ZIP|nupkg|msix)$') { continue }
      $file = Join-Path $temp [System.IO.Path]::GetFileName(($url -split '\?')[0])
      if (-not (Get-MsoaNetFetch -Uri $url -OutFile $file)) { continue }
      $unpacked = Join-Path $temp ('unpack-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
      New-Item -ItemType Directory -Path $unpacked -Force | Out-Null
      $candidate = ''
      if ($url -match '\.dll$') {
        $candidate = Join-Path $unpacked $Name
        Copy-MsoaFile -From $file -To $candidate
      }
      else {
        try { Expand-MsoaArchiveFile -Path $file -Destination $unpacked } catch { $candidate = '' }
        if ($candidate -eq '') {
          $found = Get-ChildItem -LiteralPath $unpacked -Filter $Name -Recurse -ErrorAction SilentlyContinue |
            Where-Object { -not $_.PSIsContainer } |
            Select-Object -First 1
          if ($found) { $candidate = $found.FullName }
        }
      }
      if (-not $candidate) { continue }
      if (-not (Test-MsoaLibraryArch -Path $candidate)) { continue }
      Copy-MsoaFile -From $candidate -To (Join-Path $Destination $Name)
      return $true
    }
  }
  return $false
}

# Resolve-MsoaMissingLibrary — find or fetch one DLL, next to the app.
function Resolve-MsoaMissingLibrary {
  param(
    [string]$Name = '',
    [string]$Destination = '',
    [string]$RepositoryList = ''
  )

  if (-not $Name -or -not $Destination) { return $false }
  $target = Join-Path $Destination $Name
  if (Test-Path -LiteralPath $target -PathType Leaf) { return $true }

  $found = Find-MsoaLibrary -Name $Name
  if ($found) {
    Copy-MsoaFile -From $found -To $target
    Write-MsoaOk ('{0}: copied from {1}' -f $Name, $found)
    return $true
  }

  if (Test-MsoaNetOffline) {
    Write-MsoaNote ('{0}: offline mode, nothing was downloaded (MSOA_OFFLINE=1)' -f $Name)
    return $false
  }
  Write-MsoaNote ('{0}: looking for a build online' -f $Name)
  if (Invoke-MsoaLibraryFetch -Name $Name -Destination $Destination -RepositoryList $RepositoryList) {
    Write-MsoaOk ('{0}: fetched from a release' -f $Name)
    return $true
  }
  return $false
}

# Show-MsoaLibraryAlternatives — where an open-source build can be had.
function Show-MsoaLibraryAlternatives {
  param([string]$Name = '', [string]$RepositoryList = '')

  if (-not $Name) { return 0 }
  if ($RepositoryList -and (Test-Path -LiteralPath $RepositoryList) -and (Get-Item -LiteralPath $RepositoryList).Length -gt 0) {
    Write-MsoaNote ('open-source projects that build {0}:' -f $Name)
    $shown = 0
    foreach ($line in (Get-Content -LiteralPath $RepositoryList -ErrorAction SilentlyContinue)) {
      if (-not $line) { continue }
      Write-MsoaNote ('  {0}' -f ($line -replace "`t", ' '))
      $shown++
      if ($shown -ge 3) { break }
    }
    if ($shown -gt 0) {
      Write-MsoaNote ('build one and drop the result in {0}' -f (Get-MsoaLibraryPackDir))
    }
    return $shown
  }
  Write-MsoaNote ('{0} looks vendor-only: ask the vendor for a build, or use an open-source app that does the same job' -f $Name)
  return 0
}

# Invoke-MsoaLibraryResolution — the translate step that satisfies the imports.
function Invoke-MsoaLibraryResolution {
  param(
    $Libraries = @(),
    [string]$Destination = '',
    [switch]$DryRun
  )

  $missing = @($Libraries | Where-Object { $_.State -eq 'missing' })
  if ($missing.Count -eq 0) { return @() }
  if (-not $Destination) { return @() }

  Write-MsoaStep 'missing libraries'
  if ($DryRun) {
    foreach ($item in $missing) { Write-MsoaLine ('  - would look for {0}' -f $item.Name) }
    return @($missing | ForEach-Object { $_.Name })
  }

  $repositories = Join-Path (New-MsoaTempDir) 'repos.txt'
  $unresolved = New-Object System.Collections.ArrayList
  foreach ($item in $missing) {
    if (Resolve-MsoaMissingLibrary -Name $item.Name -Destination $Destination -RepositoryList $repositories) { continue }
    Write-MsoaWarn ('{0}: no compatible build was found' -f $item.Name)
    [void]$unresolved.Add($item.Name)
  }
  foreach ($name in $unresolved) {
    [void](Show-MsoaLibraryAlternatives -Name $name -RepositoryList $repositories)
  }
  if ($unresolved.Count -eq 0) {
    Write-MsoaOk ('every missing library was satisfied ({0})' -f $missing.Count)
  }
  return , $unresolved
}
