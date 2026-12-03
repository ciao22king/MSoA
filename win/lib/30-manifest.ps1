# MSoA for Windows — the application manifest and the MSIX package.
#
# Two declarative gates exist on Windows, and both are text MSoA can read:
#
#   * the application manifest of an .exe: which Windows versions the app
#     claims, the highest build it was tested on, and whether it demands
#     elevation
#   * AppxManifest.xml inside an MSIX/APPX package: TargetDeviceFamily
#     MinVersion, which Windows enforces at install time ("this app requires
#     Windows 11"). Lowering it is the one gate translation can remove.
#
# The .exe manifest lives in an RT_MANIFEST resource; a sidecar
# <name>.exe.manifest is read too, because that is what an app without an
# embedded resource uses.

$script:MsoaManifestOsGuids = [ordered]@{
  vista = '{e2011457-1546-43c5-a5fe-008deee3d3f0}'
  win7  = '{35138b9a-5d96-4fbd-8e2d-a2440225f93a}'
  win8  = '{4a2f28e3-53b9-4441-ba9c-d69d4a4a6e38}'
  win81 = '{1f676c76-80e1-4239-95bb-83d0f6d0da78}'
  win10 = '{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}'
}

$script:MsoaGuidOsNames = @{
  '{e2011457-1546-43c5-a5fe-008deee3d3f0}' = 'Windows Vista'
  '{35138b9a-5d96-4fbd-8e2d-a2440225f93a}' = 'Windows 7'
  '{4a2f28e3-53b9-4441-ba9c-d69d4a4a6e38}' = 'Windows 8'
  '{1f676c76-80e1-4239-95bb-83d0f6d0da78}' = 'Windows 8.1'
  '{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}' = 'Windows 10 and 11'
}

# ---------------------------------------------------------------------------
# application manifest
# ---------------------------------------------------------------------------

# Get-MsoaManifestInfo <xml> — what the manifest says, or $null when it is not
# a readable assembly manifest.
function Get-MsoaManifestInfo {
  param([string]$Xml = '')

  if (-not $Xml) { return $null }
  $document = New-Object System.Xml.XmlDocument
  $document.PreserveWhitespace = $true
  try {
    $document.LoadXml($Xml)
  }
  catch {
    return $null
  }

  $info = [ordered]@{
    Identity         = ''
    Version          = ''
    ProcessorArch    = ''
    SupportedOs      = @()
    SupportedOsNames = @()
    MaxVersionTested = ''
    ExecutionLevel   = ''
    UiAccess         = ''
    DpiAware         = ''
    LongPathAware    = ''
    ActiveCodePage   = ''
    Isolation        = ''
    HasCompatibility = $false
  }

  $identity = $document.SelectSingleNode("//*[local-name()='assemblyIdentity']")
  if ($identity) {
    if ($identity.Attributes['name']) { $info.Identity = $identity.Attributes['name'].Value }
    if ($identity.Attributes['version']) { $info.Version = $identity.Attributes['version'].Value }
    if ($identity.Attributes['processorArchitecture']) {
      $info.ProcessorArch = $identity.Attributes['processorArchitecture'].Value
    }
  }

  $supported = @()
  $names = @()
  foreach ($node in $document.SelectNodes("//*[local-name()='supportedOS']")) {
    if (-not $node.Attributes['Id']) { continue }
    $id = $node.Attributes['Id'].Value
    $supported += $id
    $label = $script:MsoaGuidOsNames[$id.ToLowerInvariant()]
    if ($label) { $names += $label } else { $names += $id }
  }
  $info.SupportedOs = $supported
  $info.SupportedOsNames = $names

  $compatibility = $document.SelectSingleNode("//*[local-name()='compatibility']")
  if ($compatibility) { $info.HasCompatibility = $true }

  $tested = $document.SelectSingleNode("//*[local-name()='maxversiontested']")
  if ($tested -and $tested.Attributes['Id']) { $info.MaxVersionTested = $tested.Attributes['Id'].Value }

  $level = $document.SelectSingleNode("//*[local-name()='requestedExecutionLevel']")
  if ($level) {
    if ($level.Attributes['level']) { $info.ExecutionLevel = $level.Attributes['level'].Value }
    if ($level.Attributes['uiAccess']) { $info.UiAccess = $level.Attributes['uiAccess'].Value }
  }

  $dpi = $document.SelectSingleNode("//*[local-name()='dpiAware']")
  if ($dpi) { $info.DpiAware = $dpi.InnerText.Trim() }
  $longPaths = $document.SelectSingleNode("//*[local-name()='longPathAware']")
  if ($longPaths) { $info.LongPathAware = $longPaths.InnerText.Trim() }
  $codePage = $document.SelectSingleNode("//*[local-name()='activeCodePage']")
  if ($codePage) { $info.ActiveCodePage = $codePage.InnerText.Trim() }

  return [pscustomobject]$info
}

# Update-MsoaManifest — the three edits translation can make, all of which make
# the XML shorter or keep its length, so it always fits the resource:
#   * maxversiontested lowered to the target build
#   * requestedExecutionLevel requireAdministrator lowered to asInvoker
#   * supportedOS rewritten to an older GUID (only when asked)
function Update-MsoaManifest {
  param(
    [Parameter(Mandatory = $true)][string]$Xml,
    [int]$TargetBuild = 0,
    [switch]$AsInvoker,
    [string]$ManifestOs = '',
    [switch]$Elevate
  )

  $result = $Xml
  $changes = New-Object System.Collections.ArrayList

  if ($TargetBuild -gt 0) {
    $target = '10.0.{0}.0' -f $TargetBuild
    $pattern = '(?s)(<maxversiontested\b[^>]*?Id=")([^"]*)(")'
    $match = [regex]::Match($result, $pattern)
    if ($match.Success) {
      $current = $match.Groups[2].Value
      if ((ConvertTo-MsoaBuild $current) -gt $TargetBuild) {
        $result = [regex]::Replace($result, $pattern, ('${1}' + $target + '${3}'), 1)
        [void]$changes.Add(('maxversiontested {0} -> {1}' -f $current, $target))
      }
      else {
        [void]$changes.Add(('maxversiontested {0} left alone (not newer than the target)' -f $current))
      }
    }
  }

  if ($AsInvoker) {
    $pattern = '(?s)(<requestedExecutionLevel\b[^>]*?level=")([^"]*)(")'
    $match = [regex]::Match($result, $pattern)
    if ($match.Success) {
      $current = $match.Groups[2].Value
      if ($current -ieq 'requireAdministrator') {
        $result = [regex]::Replace($result, $pattern, '${1}asInvoker${3}', 1)
        [void]$changes.Add('requestedExecutionLevel requireAdministrator -> asInvoker')
      }
      elseif ($current -ieq 'highestAvailable') {
        $result = [regex]::Replace($result, $pattern, '${1}asInvoker${3}', 1)
        [void]$changes.Add('requestedExecutionLevel highestAvailable -> asInvoker')
      }
      else {
        [void]$changes.Add(('requestedExecutionLevel {0} left alone' -f $current))
      }
    }
  }

  if ($Elevate) {
    $pattern = '(?s)(<requestedExecutionLevel\b[^>]*?level=")([^"]*)(")'
    $match = [regex]::Match($result, $pattern)
    if ($match.Success -and $match.Groups[2].Value -ine 'requireAdministrator') {
      $result = [regex]::Replace($result, $pattern, '${1}requireAdministrator${3}', 1)
      [void]$changes.Add('requestedExecutionLevel -> requireAdministrator')
    }
  }

  if ($ManifestOs) {
    $key = $ManifestOs.ToLowerInvariant()
    if ($script:MsoaManifestOsGuids.Contains($key)) {
      $target = $script:MsoaManifestOsGuids[$key]
      $pattern = '(?s)(<supportedOS\b[^>]*?Id=")([^"]*)(")'
      $current = ''
      $match = [regex]::Match($result, $pattern)
      if ($match.Success) { $current = $match.Groups[2].Value }
      if ($current -and $current -ne $target) {
        $result = [regex]::Replace($result, $pattern, ('${1}' + $target + '${3}'), 1)
        [void]$changes.Add(('supportedOS {0} -> {1}' -f $current, $target))
      }
      else {
        [void]$changes.Add(('supportedOS left alone (no supportedOS entry)' ))
      }
    }
    else {
      [void]$changes.Add(('supportedOS not changed: unknown target {0}' -f $ManifestOs))
    }
  }

  return [pscustomobject]@{
    Xml        = $result
    Changed    = ($result -ne $Xml)
    Changes    = @($changes)
  }
}

# ---------------------------------------------------------------------------
# MSIX / APPX
# ---------------------------------------------------------------------------

function Initialize-MsoaZipSupport {
  try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
  }
  catch {
    # Already loaded on PowerShell 7; only a failure here matters.
  }
}

# Test-MsoaMsix — is this path a package, or an unpacked package folder?
function Test-MsoaMsix {
  param([string]$Path = '')
  if (-not $Path) { return $false }
  if (Test-Path -LiteralPath $Path -PathType Container) {
    return (Test-Path -LiteralPath (Join-Path $Path 'AppxManifest.xml') -PathType Leaf)
  }
  switch -regex ($Path.ToLowerInvariant()) {
    '\.(msix|appx|msixbundle|appxbundle|msixupload|appxupload)$' { return $true }
  }
  return $false
}

function Test-MsoaMsixBundle {
  param([string]$Path = '')
  return ($Path -match '\.(msixbundle|appxbundle|msixupload|appxupload)$')
}

# Read-MsoaZipEntryText — one entry from a zip as text, or $null.
function Read-MsoaZipEntryText {
  param([string]$Path, [string]$Entry)
  Initialize-MsoaZipSupport
  $archive = $null
  try {
    $archive = [System.IO.Compression.ZipFile]::OpenRead($Path)
    foreach ($item in $archive.Entries) {
      if ($item.FullName -ine $Entry) { continue }
      $stream = $item.Open()
      $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
      $text = $reader.ReadToEnd()
      $reader.Dispose()
      $stream.Dispose()
      return $text
    }
  }
  catch {
    return $null
  }
  finally {
    if ($archive) { $archive.Dispose() }
  }
  return $null
}

# Get-MsoaMsixInfo <path> — identity, gate, dependencies and architectures.
function Get-MsoaMsixInfo {
  param([Parameter(Mandatory = $true)][string]$Path)

  $info = [ordered]@{
    Kind               = 'msix'
    IsBundle           = $false
    Name               = ''
    Publisher          = ''
    Version            = ''
    Arch               = 'unknown'
    DisplayName        = ''
    PublisherDisplay   = ''
    Description        = ''
    TargetFamily       = ''
    MinVersion         = ''
    MinBuild           = 0
    MaxVersionTested   = ''
    Dependencies       = @()
    Applications       = @()
    Capabilities       = @()
    Manifest           = $null
    ManifestEntry      = 'AppxManifest.xml'
    Architectures      = @()
    Error              = ''
  }

  $xml = $null
  if (Test-Path -LiteralPath $Path -PathType Container) {
    $file = Join-Path $Path 'AppxManifest.xml'
    $entry = 'AppxManifest.xml'
    if (Test-Path -LiteralPath $file -PathType Leaf) {
      $xml = [System.IO.File]::ReadAllText($file)
    }
  }
  elseif (Test-MsoaMsixBundle $Path) {
    $info.IsBundle = $true
    $xml = Read-MsoaZipEntryText -Path $Path -Entry 'AppxBundleManifest.xml'
    $entry = 'AppxBundleManifest.xml'
  }
  else {
    $xml = Read-MsoaZipEntryText -Path $Path -Entry 'AppxManifest.xml'
    $entry = 'AppxManifest.xml'
  }

  if (-not $xml) {
    $info.Error = 'no AppxManifest.xml in the package'
    return [pscustomobject]$info
  }
  $info.Manifest = $xml
  $info.ManifestEntry = $entry

  $document = New-Object System.Xml.XmlDocument
  try { $document.LoadXml($xml) }
  catch {
    $info.Error = 'AppxManifest.xml is not valid XML'
    return [pscustomobject]$info
  }

  $identity = $document.SelectSingleNode("//*[local-name()='Identity']")
  if ($identity) {
    $info.Name = [string]$identity.Attributes['Name'].Value
    $info.Publisher = [string]$identity.Attributes['Publisher'].Value
    $info.Version = [string]$identity.Attributes['Version'].Value
    if ($identity.Attributes['ProcessorArchitecture']) {
      $info.Arch = ConvertTo-MsoaArchName ([string]$identity.Attributes['ProcessorArchitecture'].Value)
    }
  }
  foreach ($tag in @(
      @('DisplayName', 'DisplayName'),
      @('PublisherDisplayName', 'PublisherDisplay'),
      @('Description', 'Description'))) {
    $node = $document.SelectSingleNode(("//*[local-name()='{0}']" -f $tag[0]))
    if ($node) { $info[$tag[1]] = $node.InnerText.Trim() }
  }

  $families = $document.SelectNodes("//*[local-name()='TargetDeviceFamily']")
  foreach ($family in $families) {
    $name = [string]$family.Attributes['Name'].Value
    if ($info.TargetFamily -and $name -notmatch 'Desktop') { continue }
    $info.TargetFamily = $name
    $info.MinVersion = [string]$family.Attributes['MinVersion'].Value
    $info.MaxVersionTested = [string]$family.Attributes['MaxVersionTested'].Value
    $info.MinBuild = ConvertTo-MsoaBuild $info.MinVersion
  }

  $dependencies = New-Object System.Collections.ArrayList
  foreach ($node in $document.SelectNodes("//*[local-name()='PackageDependency']")) {
    [void]$dependencies.Add([pscustomobject]@{
        Name      = [string]$node.Attributes['Name'].Value
        MinVersion = [string]$node.Attributes['MinVersion'].Value
        Publisher = [string]$node.Attributes['Publisher'].Value
      })
  }
  $info.Dependencies = @($dependencies)

  $applications = New-Object System.Collections.ArrayList
  foreach ($node in $document.SelectNodes("//*[local-name()='Application']")) {
    [void]$applications.Add([pscustomobject]@{
        Id         = [string]$node.Attributes['Id'].Value
        Executable = [string]$node.Attributes['Executable'].Value
        EntryPoint = [string]$node.Attributes['EntryPoint'].Value
      })
  }
  $info.Applications = @($applications)

  $capabilities = New-Object System.Collections.ArrayList
  foreach ($node in $document.SelectNodes("//*[local-name()='Capability']")) {
    $value = [string]$node.Attributes['Name'].Value
    if ($value) { [void]$capabilities.Add($value) }
  }
  $info.Capabilities = @($capabilities)

  if ($info.IsBundle) {
    $architectures = New-Object System.Collections.ArrayList
    foreach ($node in $document.SelectNodes("//*[local-name()='Package']")) {
      $arch = [string]$node.Attributes['Architecture'].Value
      if ($arch) { [void]$architectures.Add((ConvertTo-MsoaArchName $arch)) }
    }
    $info.Architectures = @($architectures | Select-Object -Unique)
  }

  return [pscustomobject]$info
}

# Expand-MsoaMsix — unpack a package into a directory, minus its signature.
function Expand-MsoaMsix {
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [Parameter(Mandatory = $true)][string]$Destination
  )

  Initialize-MsoaZipSupport
  $separator = [System.IO.Path]::DirectorySeparatorChar
  $archive = [System.IO.Compression.ZipFile]::OpenRead($Path)
  try {
    foreach ($entry in $archive.Entries) {
      if ($entry.FullName.EndsWith('/')) { continue }
      if ($entry.FullName -match '(^|/)AppxSignature\.p7x$') { continue }
      $relative = $entry.FullName -replace '/', [regex]::Escape([string]$separator)
      $target = Join-Path $Destination $relative
      $parent = Split-Path -Parent $target
      if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
      }
      [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
    }
  }
  finally {
    $archive.Dispose()
  }
}

# Update-MsoaMsixManifest — lower TargetDeviceFamily MinVersion.
function Update-MsoaMsixManifest {
  param(
    [Parameter(Mandatory = $true)][string]$Xml,
    [int]$TargetBuild = 0
  )

  if ($TargetBuild -le 0) {
    return [pscustomobject]@{ Xml = $Xml; Changed = $false; Changes = @() }
  }
  $target = '10.0.{0}.0' -f $TargetBuild
  $changes = New-Object System.Collections.ArrayList
  $result = $Xml

  $pattern = '(?s)(<TargetDeviceFamily\b[^>]*?MinVersion=")([^"]*)(")'
  $match = [regex]::Match($result, $pattern)
  if ($match.Success) {
    $current = $match.Groups[2].Value
    if ((ConvertTo-MsoaBuild $current) -gt $TargetBuild) {
      $result = [regex]::Replace($result, $pattern, ('${1}' + $target + '${3}'), 1)
      [void]$changes.Add(('MinVersion {0} -> {1}' -f $current, $target))
    }
    else {
      [void]$changes.Add(('MinVersion {0} already satisfies build {1}' -f $current, $TargetBuild))
    }
  }

  $pattern = '(?s)(<TargetDeviceFamily\b[^>]*?MaxVersionTested=")([^"]*)(")'
  $match = [regex]::Match($result, $pattern)
  if ($match.Success) {
    $current = $match.Groups[2].Value
    if ((ConvertTo-MsoaBuild $current) -lt $TargetBuild) {
      $result = [regex]::Replace($result, $pattern, ('${1}' + $target + '${3}'), 1)
      [void]$changes.Add(('MaxVersionTested {0} -> {1}' -f $current, $target))
    }
  }

  return [pscustomobject]@{
    Xml     = $result
    Changed = ($result -ne $Xml)
    Changes = @($changes)
  }
}
