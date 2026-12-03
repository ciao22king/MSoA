# MSoA for Windows — the one network layer.
#
# Every request MSoA makes goes through Invoke-MsoaWebRequest and Get-MsoaNetFetch:
# the GitHub release API, the build table, the CDN mirror and the installer. One
# place decides how a request is made, so a bad Wi-Fi minute, a rate limit or a
# proxy are handled once instead of in every command:
#
#   * a timeout and retries on a transient failure
#   * a real User-Agent (the GitHub API rejects requests without one)
#   * an optional token for api.github.com, so a shared IP does not run into the
#     anonymous 60 requests/hour limit
#   * a mirror: raw.githubusercontent.com content also exists on jsDelivr, used
#     when the raw host does not answer
#   * a conditional cache (ETag / If-None-Match), with the last good copy used
#     when the network is down
#   * MSOA_OFFLINE=1, which turns every request into an immediate, honest
#     failure instead of a stall on a machine with no network
#
# Environment: MSOA_OFFLINE, MSOA_NET_TIMEOUT, MSOA_NET_RETRIES,
# MSOA_GITHUB_TOKEN (GITHUB_TOKEN and GH_TOKEN are read too), MSOA_MIRROR,
# MSOA_CACHE_TTL, MSOA_REPO, MSOA_REF. The token is sent as a header and never
# printed, logged or written anywhere.

$script:NET_Status = ''
$script:NET_Time = ''
$script:NET_Error = ''
$script:NET_Via = ''
$script:NET_ETag = ''
$script:NET_Mirrored = $false
$script:NET_Cache = 'none'

# ---------------------------------------------------------------------------
# configuration
# ---------------------------------------------------------------------------

function Test-MsoaNetOffline {
  switch -regex ("$($env:MSOA_OFFLINE)") {
    '^(1|yes|true|on)$' { return $true }
  }
  return $false
}

function Get-MsoaNetNumber {
  param([string]$Value = '', [int]$Fallback = 0)
  if ($Value -match '^[0-9]+$') { return [int]$Value }
  return $Fallback
}

function Get-MsoaNetTimeout { return (Get-MsoaNetNumber -Value $env:MSOA_NET_TIMEOUT -Fallback 30) }
function Get-MsoaNetRetries { return (Get-MsoaNetNumber -Value $env:MSOA_NET_RETRIES -Fallback 2) }
function Get-MsoaNetCacheTtl { return (Get-MsoaNetNumber -Value $env:MSOA_CACHE_TTL -Fallback 300) }

function Get-MsoaNetToken {
  $token = $env:MSOA_GITHUB_TOKEN
  if (-not $token) { $token = $env:GITHUB_TOKEN }
  if (-not $token) { $token = $env:GH_TOKEN }
  return $token
}

function Get-MsoaNetMirrorMode {
  switch -regex ("$($env:MSOA_MIRROR)") {
    '^(off|no|0)$' { return 'off' }
  }
  return 'auto'
}

function Get-MsoaNetState {
  if (Test-MsoaNetOffline) { return 'offline (MSOA_OFFLINE=1)' }
  return 'online'
}

function Get-MsoaNetUserAgent {
  $arch = Get-MsoaHostArch
  $hostName = 'Windows'
  if (-not $script:MsoaIsWindows) { $hostName = [System.Environment]::OSVersion.Platform.ToString() }
  return ('msoa/{0} ({1}; {2}; PowerShell {3})' -f $script:MsoaVersion, $hostName, $arch, $PSVersionTable.PSVersion.ToString())
}

function Get-MsoaRepoSlug {
  if ($env:MSOA_REPO) { return $env:MSOA_REPO }
  return 'ciao22king/MSoA'
}

function Get-MsoaRef {
  if ($env:MSOA_REF) { return $env:MSOA_REF }
  return 'main'
}

# ---------------------------------------------------------------------------
# mirrors
# ---------------------------------------------------------------------------

function Get-MsoaNetCandidates {
  param([string]$Uri = '')
  $candidates = @($Uri)
  if ((Get-MsoaNetMirrorMode) -ne 'auto') { return $candidates }
  if ($Uri -notmatch '^https://raw\.githubusercontent\.com/') { return $candidates }
  $rest = $Uri.Substring('https://raw.githubusercontent.com/'.Length)
  $parts = @($rest -split '/', 4)
  if ($parts.Count -lt 4) { return $candidates }
  $owner = $parts[0]
  $repo = $parts[1]
  $ref = $parts[2]
  $path = $parts[3]
  if (-not $owner -or -not $repo -or -not $ref -or -not $path) { return $candidates }
  $candidates += ('https://cdn.jsdelivr.net/gh/{0}/{1}@{2}/{3}' -f $owner, $repo, $ref, $path)
  return $candidates
}

# ---------------------------------------------------------------------------
# requests
# ---------------------------------------------------------------------------

# Invoke-MsoaWebRequest — the only place that talks HTTP.
# Returns StatusCode (0 when no response arrived), Body, ETag, Seconds, Error.
function Invoke-MsoaWebRequest {
  param(
    [Parameter(Mandatory = $true)][string]$Uri,
    [string]$OutFile = '',
    [hashtable]$Headers = @{},
    [int]$TimeoutSec = 30,
    [string]$UserAgent = ''
  )

  $watch = [System.Diagnostics.Stopwatch]::StartNew()
  $result = [ordered]@{
    StatusCode = 0
    Body       = $null
    ETag       = $null
    Seconds    = 0
    Error      = $null
  }

  $request = @{
    Uri                = $Uri
    TimeoutSec         = $TimeoutSec
    MaximumRedirection = 5
    ErrorAction        = 'Stop'
  }
  if ($PSVersionTable.PSVersion.Major -lt 6) { $request['UseBasicParsing'] = $true }
  if ($UserAgent) { $request['UserAgent'] = $UserAgent }
  if ($Headers -and $Headers.Count -gt 0) { $request['Headers'] = $Headers }
  if ($OutFile) {
    $request['OutFile'] = $OutFile
    # Invoke-WebRequest answers with nothing once it writes a file, unless it is
    # asked to pass the response through; -PassThru exists from PowerShell 6 on.
    if ($PSVersionTable.PSVersion.Major -ge 6) { $request['PassThru'] = $true }
  }

  try {
    $response = Invoke-WebRequest @request
    if ($response -and $response.StatusCode) { $result.StatusCode = [int]$response.StatusCode }
    elseif ($OutFile -and (Test-Path -LiteralPath $OutFile)) { $result.StatusCode = 200 }
    if (-not $OutFile -and $response) { $result.Body = [string]$response.Content }
    if ($response) { $result.ETag = Get-MsoaHeaderValue -Headers $response.Headers -Name 'ETag' }
  }
  catch {
    $status = 0
    try {
      if ($_.Exception.Response -and $_.Exception.Response.StatusCode) {
        $status = [int]$_.Exception.Response.StatusCode
      }
    }
    catch {
      $status = 0
    }
    $result.StatusCode = $status
    if ($status -eq 0) { $result.Error = $_.Exception.Message }
  }
  finally {
    $watch.Stop()
    $result.Seconds = [Math]::Round($watch.Elapsed.TotalSeconds, 3)
  }
  return [pscustomobject]$result
}

# Get-MsoaHeaderValue — a header from either PowerShell's header collection.
function Get-MsoaHeaderValue {
  param($Headers, [string]$Name = '')
  if (-not $Headers -or -not $Name) { return $null }
  if ($Headers.PSObject.Methods['TryGetValues']) {
    $values = $null
    if ($Headers.TryGetValues($Name, [ref]$values)) {
      $list = @($values)
      if ($list.Count -gt 0) { return [string]$list[0] }
    }
    return $null
  }
  if ($Headers -is [System.Collections.IDictionary]) {
    foreach ($key in $Headers.Keys) {
      if ($key -ieq $Name) {
        $value = $Headers[$key]
        if ($value -is [array]) { return [string]$value[0] }
        return [string]$value
      }
    }
  }
  foreach ($property in $Headers.PSObject.Properties) {
    if ($property.Name -ieq $Name) {
      $value = $property.Value
      if ($value -is [array]) { return [string]$value[0] }
      return [string]$value
    }
  }
  return $null
}

# Get-MsoaNetFetch — one URL, with retries, mirror and the shared policy.
function Get-MsoaNetFetch {
  param(
    [Parameter(Mandatory = $true)][string]$Uri,
    [string]$OutFile = '',
    [hashtable]$Headers = @{},
    [string]$IfNoneMatch = ''
  )

  $script:NET_Via = ''
  $script:NET_Mirrored = $false
  $script:NET_Error = ''
  $script:NET_Status = ''
  $script:NET_Time = ''
  $script:NET_ETag = ''

  if (Test-MsoaNetOffline) {
    $script:NET_Error = 'offline mode (MSOA_OFFLINE=1)'
    return $false
  }

  $requestHeaders = @{}
  foreach ($key in $Headers.Keys) { $requestHeaders[$key] = $Headers[$key] }
  if ($IfNoneMatch) { $requestHeaders['If-None-Match'] = $IfNoneMatch }
  if ($Uri -match '^https://api\.github\.com/') {
    $token = Get-MsoaNetToken
    if ($token) { $requestHeaders['Authorization'] = 'Bearer ' + $token }
    $requestHeaders['Accept'] = 'application/vnd.github+json'
    $requestHeaders['X-GitHub-Api-Version'] = '2022-11-28'
  }

  $attempts = (Get-MsoaNetRetries) + 1
  $lastError = ''
  foreach ($candidate in @(Get-MsoaNetCandidates -Uri $Uri)) {
    for ($attempt = 1; $attempt -le $attempts; $attempt++) {
      $response = Invoke-MsoaWebRequest -Uri $candidate -OutFile $OutFile -Headers $requestHeaders `
        -TimeoutSec (Get-MsoaNetTimeout) -UserAgent (Get-MsoaNetUserAgent)
      $script:NET_Status = [string]$response.StatusCode
      $script:NET_Time = [string]$response.Seconds
      if ($response.Error) { $lastError = [string]$response.Error }

      # 304 is a success: the cached copy is the answer.
      if ($response.StatusCode -ge 200 -and $response.StatusCode -lt 300) {
        $script:NET_Via = $candidate
        $script:NET_Mirrored = ($candidate -ne $Uri)
        if ($response.ETag) { $script:NET_ETag = $response.ETag }
        return $true
      }
      if ($response.StatusCode -eq 304) {
        $script:NET_Via = $candidate
        $script:NET_Mirrored = ($candidate -ne $Uri)
        return $true
      }

      if ($response.StatusCode -ge 500 -and $attempt -lt $attempts) {
        Start-Sleep -Seconds 1
        continue
      }
      break
    }
  }

  $via = $script:NET_Via
  if (-not $via) { $via = $Uri }
  if ($script:NET_Status) {
    $script:NET_Error = ('HTTP {0} from {1}' -f $script:NET_Status, $via)
    if ($Uri -match '^https://api\.github\.com/' -and $script:NET_Status -match '^(403|429)$' -and -not (Get-MsoaNetToken)) {
      $script:NET_Error = $script:NET_Error + ' (rate limited: set MSOA_GITHUB_TOKEN)'
    }
  }
  else {
    $script:NET_Error = ('could not reach {0}' -f $Uri)
    if ($lastError) { $script:NET_Error = $script:NET_Error + (': ' + $lastError) }
  }
  return $false
}

# Get-MsoaNetHeader — a header from the last response, in PowerShell terms.
function Get-MsoaNetJsonField {
  param([string]$Text = '', [string]$Name = '')
  if (-not $Text) { return '' }
  try {
    $data = ConvertFrom-Json -InputObject $Text
    if ($data.PSObject.Properties[$Name]) { return [string]$data.PSObject.Properties[$Name].Value }
  }
  catch {
    return ''
  }
  return ''
}

# ---------------------------------------------------------------------------
# cache
# ---------------------------------------------------------------------------

function Get-MsoaNetCacheDir { return (Join-Path $script:MsoaStateDir 'cache') }

function Get-MsoaNetCacheKey {
  param([string]$Uri = '')
  $sha = [System.Security.Cryptography.SHA1]::Create()
  try {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Uri)
    $hash = $sha.ComputeHash($bytes)
    $text = ''
    foreach ($byte in $hash) { $text = $text + $byte.ToString('x2') }
    return $text.Substring(0, 16)
  }
  finally {
    $sha.Dispose()
  }
}

function Get-MsoaFileAge {
  param([string]$Path = '')
  if (-not (Test-Path -LiteralPath $Path)) { return -1 }
  $item = Get-Item -LiteralPath $Path
  return [int]((Get-Date) - $item.LastWriteTime).TotalSeconds
}

# Get-MsoaNetCached <uri> <out> [max-age]
#   fresh        the cached copy is younger than max-age, no request was made
#   downloaded   a new copy was fetched and stored
#   revalidated  the server answered 304, the cached copy was reused
#   stale        the network failed and the last good copy was used
#   none         nothing could be used
function Get-MsoaNetCached {
  param(
    [Parameter(Mandatory = $true)][string]$Uri,
    [Parameter(Mandatory = $true)][string]$OutFile,
    [int]$MaxAge = -1
  )

  $script:NET_Cache = 'none'
  if ($MaxAge -lt 0) { $MaxAge = Get-MsoaNetCacheTtl }

  $dir = Get-MsoaNetCacheDir
  try { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  catch { }

  $key = Get-MsoaNetCacheKey -Uri $Uri
  $data = Join-Path $dir ('get-' + $key + '.data')
  $meta = Join-Path $dir ('get-' + $key + '.meta')
  $etag = ''
  if (Test-Path -LiteralPath $meta) {
    try {
      $stored = ConvertFrom-Json -InputObject (Read-MsoaTextFile -Path $meta)
      if ($stored.PSObject.Properties['etag']) { $etag = [string]$stored.etag }
    }
    catch { $etag = '' }
  }

  if ((Test-Path -LiteralPath $data) -and $MaxAge -gt 0) {
    $age = Get-MsoaFileAge -Path $data
    if ($age -ge 0 -and $age -lt $MaxAge) {
      Copy-MsoaFile -From $data -To $OutFile
      $script:NET_Cache = 'fresh'
      return $true
    }
  }

  if ($etag) {
    if (Get-MsoaNetFetch -Uri $Uri -OutFile $OutFile -IfNoneMatch $etag) {
      if ($script:NET_Status -eq '304' -and (Test-Path -LiteralPath $data)) {
        Copy-MsoaFile -From $data -To $OutFile
        $script:NET_Cache = 'revalidated'
        return $true
      }
      if (-not (Test-Path -LiteralPath $OutFile)) { return (Restore-MsoaNetStale -Data $data -OutFile $OutFile) }
      Copy-MsoaFile -From $OutFile -To $data
      Write-MsoaTextFile -Path $meta -Text (ConvertTo-MsoaJson ([ordered]@{
            url     = $Uri
            fetched = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
            etag    = $script:NET_ETag
          }))
      $script:NET_Cache = 'downloaded'
      return $true
    }
  }
  elseif (Get-MsoaNetFetch -Uri $Uri -OutFile $OutFile) {
    if (-not (Test-Path -LiteralPath $OutFile)) { return (Restore-MsoaNetStale -Data $data -OutFile $OutFile) }
    Copy-MsoaFile -From $OutFile -To $data
    Write-MsoaTextFile -Path $meta -Text (ConvertTo-MsoaJson ([ordered]@{
          url     = $Uri
          fetched = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
          etag    = $script:NET_ETag
        }))
    $script:NET_Cache = 'downloaded'
    return $true
  }

  return (Restore-MsoaNetStale -Data $data -OutFile $OutFile)
}

# Restore-MsoaNetStale — the last good copy is better than no answer at all.
function Restore-MsoaNetStale {
  param([string]$Data = '', [string]$OutFile = '')
  if ($Data -and $OutFile -and (Test-Path -LiteralPath $Data)) {
    Copy-MsoaFile -From $Data -To $OutFile
    $script:NET_Cache = 'stale'
    return $true
  }
  return $false
}

# ---------------------------------------------------------------------------
# online
# ---------------------------------------------------------------------------

function Invoke-MsoaOnlineProbe {
  param(
    [string]$Label = '',
    [string]$Uri = '',
    [string]$BodyFile = '',
    [string]$ResultsFile = ''
  )
  $ok = $false
  $script:NET_Via = ''
  if (Get-MsoaNetFetch -Uri $Uri -OutFile $BodyFile) { $ok = $true }
  $error_ = $script:NET_Error
  if (-not $error_) { $error_ = '' }
  $error_ = $error_ -replace "`t", ' '
  $row = [ordered]@{
    name    = $Label
    url     = $Uri
    ok      = $ok
    status  = $(if ($script:NET_Status) { $script:NET_Status } else { '-' })
    seconds = $(if ($script:NET_Time) { $script:NET_Time } else { '-' })
    via     = $(if ($script:NET_Via) { $script:NET_Via } else { $Uri })
    error   = $error_
  }
  Add-Content -LiteralPath $ResultsFile -Value (ConvertTo-MsoaJson $row -Compress)
  return $ok
}

function Read-MsoaOnlineResults {
  param([string]$ResultsFile = '')
  $rows = New-Object System.Collections.ArrayList
  if (-not (Test-Path -LiteralPath $ResultsFile)) { return @($rows) }
  foreach ($line in (Get-Content -LiteralPath $ResultsFile -ErrorAction SilentlyContinue)) {
    if (-not $line) { continue }
    try { [void]$rows.Add((ConvertFrom-Json -InputObject $line)) }
    catch { }
  }
  return @($rows)
}

function Write-MsoaOnlineRows {
  param($Rows)
  foreach ($row in $Rows) {
    if ($row.ok) {
      Write-MsoaField $row.name ('{0} in {1}s' -f $row.status, $row.seconds)
      Write-MsoaNote $row.url
      if ($row.via -ne $row.url) { Write-MsoaNote ('via ' + $row.via) }
    }
    else {
      Write-MsoaWarn ('{0}: {1}' -f $row.name, $(if ($row.error) { $row.error } else { 'no response' }))
      Write-MsoaNote $row.url
    }
  }
}

function Invoke-MsoaOnline {
  param([string[]]$Arguments = @())

  $asJson = $false
  $strict = $false
  for ($index = 0; $index -lt $Arguments.Count; $index++) {
    $argument = $Arguments[$index]
    if ($argument -eq '--json') { $asJson = $true; continue }
    if ($argument -eq '--strict') { $strict = $true; continue }
    if ($argument -match '^--timeout=(.+)$') { $env:MSOA_NET_TIMEOUT = $Matches[1]; continue }
    if ($argument -eq '--timeout') {
      if ($index + 1 -ge $Arguments.Count) { Stop-Msoa '--timeout needs a value in seconds (--timeout 10)' }
      $index++
      $env:MSOA_NET_TIMEOUT = $Arguments[$index]
      continue
    }
    if ($argument -match '^-') {
      Stop-Msoa ("online: unknown option: {0} (see: msoa help online)" -f $argument)
    }
    Stop-Msoa 'online takes no arguments'
  }

  $repo = Get-MsoaRepoSlug
  $ref = Get-MsoaRef
  $temp = New-MsoaTempDir
  $resultsFile = Join-Path $temp 'endpoints.ndjson'
  Write-MsoaTextFile -Path $resultsFile -Text ''

  $apiUrl = 'https://api.github.com/repos/{0}' -f $repo
  $tableUrl = 'https://raw.githubusercontent.com/{0}/{1}/data/win-builds.tsv' -f $repo, $ref
  $mirrorUrl = 'https://cdn.jsdelivr.net/gh/{0}@{1}/data/win-builds.tsv' -f $repo, $ref

  if (-not (Test-MsoaNetOffline)) {
    [void](Invoke-MsoaOnlineProbe -Label 'github api' -Uri $apiUrl -BodyFile (Join-Path $temp 'api.json') -ResultsFile $resultsFile)
    [void](Invoke-MsoaOnlineProbe -Label 'build table' -Uri $tableUrl -BodyFile (Join-Path $temp 'table.tsv') -ResultsFile $resultsFile)
    [void](Invoke-MsoaOnlineProbe -Label 'mirror (jsdelivr)' -Uri $mirrorUrl -BodyFile (Join-Path $temp 'mirror.tsv') -ResultsFile $resultsFile)
  }

  $rows = Read-MsoaOnlineResults -ResultsFile $resultsFile
  $okCount = 0
  $failedCount = 0
  foreach ($row in $rows) {
    if ($row.ok) { $okCount++ } else { $failedCount++ }
  }

  if ($asJson) {
    $endpoints = New-Object System.Collections.ArrayList
    foreach ($row in $rows) {
      $entry = [ordered]@{
        name    = $row.name
        url     = $row.url
        ok      = [bool]$row.ok
        status  = $row.status
        seconds = $row.seconds
      }
      if ($row.via -ne $row.url) { $entry['via'] = $row.via }
      if (-not $row.ok -and $row.error) { $entry['error'] = $row.error }
      [void]$endpoints.Add($entry)
    }
    $document = [ordered]@{
      schema    = 1
      offline   = (Test-MsoaNetOffline)
      host      = (Get-MsoaHostDescription)
      userAgent = (Get-MsoaNetUserAgent)
      timeout   = (Get-MsoaNetTimeout)
      retries   = (Get-MsoaNetRetries)
      mirror    = (Get-MsoaNetMirrorMode)
      token     = [bool](Get-MsoaNetToken)
      cache     = (Get-MsoaNetCacheDir)
      endpoints = @($endpoints)
      feeds     = @()
      summary   = [ordered]@{ reachable = $okCount; failed = $failedCount }
    }
    Write-MsoaLine (ConvertTo-MsoaJson $document)
    if ($strict -and $failedCount -gt 0) { return 1 }
    return 0
  }

  Write-MsoaHeading 'MSoA online'
  Write-MsoaField 'host' (Get-MsoaHostDescription)
  Write-MsoaField 'network' (Get-MsoaNetState)
  Write-MsoaField 'user agent' (Get-MsoaNetUserAgent)
  Write-MsoaField 'timeout' ('{0}s ({1} retries)' -f (Get-MsoaNetTimeout), (Get-MsoaNetRetries))
  if (Get-MsoaNetToken) {
    Write-MsoaField 'github token' 'set (authenticated requests)'
  }
  else {
    Write-MsoaField 'github token' 'not set (anonymous: 60 requests/hour)'
  }
  Write-MsoaField 'mirror' (Get-MsoaNetMirrorMode)
  Write-MsoaField 'cache' ('{0} ({1}s)' -f (Get-MsoaNetCacheDir), (Get-MsoaNetCacheTtl))

  Write-MsoaStep 'endpoints'
  if (Test-MsoaNetOffline) {
    Write-MsoaNote 'offline mode: no request was made (MSOA_OFFLINE=1)'
  }
  else {
    Write-MsoaOnlineRows -Rows $rows
  }

  Write-MsoaStep 'summary'
  Write-MsoaField 'reachable' $okCount
  Write-MsoaField 'failed' $failedCount
  if ($failedCount -gt 0) {
    if (-not (Get-MsoaNetToken)) {
      Write-MsoaNote 'a GitHub token (MSOA_GITHUB_TOKEN) lifts the anonymous rate limit'
    }
    Write-MsoaNote 'the CDN mirror is used automatically for raw.githubusercontent.com'
    Write-MsoaNote 'offline mode is MSOA_OFFLINE=1; more in: msoa help online'
  }

  if ($strict -and $failedCount -gt 0) { return 1 }
  return 0
}

# ---------------------------------------------------------------------------
# self-update
# ---------------------------------------------------------------------------

# Get-MsoaLatestRelease — the newest published tag, or nothing.
function Get-MsoaLatestRelease {
  $repo = Get-MsoaRepoSlug
  $temp = New-MsoaTempDir
  $file = Join-Path $temp 'release.json'
  $uri = 'https://api.github.com/repos/{0}/releases/latest' -f $repo
  if (-not (Get-MsoaNetFetch -Uri $uri -OutFile $file)) { return '' }
  $text = Read-MsoaTextFile -Path $file
  $tag = Get-MsoaNetJsonField -Text $text -Name 'tag_name'
  if ($tag -match '^v?[0-9]') {
    $script:MSOA_RELEASE_TEXT = $text
    return $tag
  }
  return ''
}

function Invoke-MsoaSelfUpdate {
  param([string[]]$Arguments = @())

  $dryRun = $false
  foreach ($argument in $Arguments) {
    if ($argument -match '^(--dry-run|-n|--check|-c)$') { $dryRun = $true; continue }
    if ($argument -match '^-') { Stop-Msoa ("self-update: unknown option: {0}" -f $argument) }
    Stop-Msoa 'self-update takes no arguments'
  }

  Assert-MsoaWindows 'msoa self-update'
  if (Test-MsoaNetOffline) { Stop-Msoa 'offline mode (MSOA_OFFLINE=1): cannot check for a new release' }

  $repo = Get-MsoaRepoSlug
  $ref = Get-MsoaRef
  $current = $script:MsoaVersion
  $script:MSOA_RELEASE_TEXT = ''

  Write-MsoaHeading 'MSoA self-update'
  $tag = ''
  try { $tag = Get-MsoaLatestRelease } catch { $tag = '' }

  if ($tag) {
    $ref = $tag
    Write-MsoaField 'latest release' $tag
    $published = Get-MsoaNetJsonField -Text $script:MSOA_RELEASE_TEXT -Name 'published_at'
    if ($published) { Write-MsoaField 'published' $published }
    if ($tag.TrimStart('v') -eq $current) {
      Write-MsoaOk ('MSoA is already on the latest release ({0})' -f $current)
      return 0
    }
  }
  else {
    Write-MsoaWarn ('no published release found on GitHub ({0}); updating from {1} ({2})' -f `
        $(if ($script:NET_Error) { $script:NET_Error } else { 'empty response' }), $repo, $ref)
  }

  Write-MsoaField 'installed' $current
  Write-MsoaField 'target' $ref

  $installUri = 'https://raw.githubusercontent.com/{0}/{1}/install.ps1' -f $repo, $ref
  if ($dryRun) {
    Write-MsoaNote ('dry run: would download {0}' -f $installUri)
    Write-MsoaNote 'and run install.ps1 -Ref <target> against this installation'
    return 0
  }

  $temp = New-MsoaTempDir
  $script = Join-Path $temp 'install.ps1'
  if (-not (Get-MsoaNetFetch -Uri $installUri -OutFile $script)) {
    Stop-Msoa ('could not download {0} ({1})' -f $installUri, $(if ($script:NET_Error) { $script:NET_Error } else { 'no response' }))
  }
  if (-not (Select-String -LiteralPath $script -Pattern 'MSoA' -Quiet)) {
    Stop-Msoa 'the downloaded installer does not look like install.ps1; nothing was run'
  }

  $shell = 'powershell.exe'
  if ($PSVersionTable.PSVersion.Major -ge 6) { $shell = (Get-Process -Id $PID).Path }
  $prefix = Split-Path -Parent (Split-Path -Parent $script:MsoaRoot)
  try {
    & $shell -NoProfile -ExecutionPolicy Bypass -File $script -Ref $ref -Prefix $prefix -Force
    if ($LASTEXITCODE -ne 0) {
      Stop-Msoa 'the installer failed; reinstall with the command from the README'
    }
  }
  catch {
    Stop-Msoa ('the installer failed: {0}' -f $_.Exception.Message)
  }
  Write-MsoaOk ('MSoA updated to {0}' -f $tag.TrimStart('v'))
  return 0
}
