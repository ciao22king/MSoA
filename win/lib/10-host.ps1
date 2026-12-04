# MSoA for Windows — the host: which Windows this is, which CPU, and what the
# build number is called.
#
# MSOA_OS_VERSION, MSOA_OS_BUILD, MSOA_ARCH and MSOA_OS_PRODUCT exist so the
# test suite (and a developer on a non-Windows host) can describe a Windows
# machine that is not the one running the code.

$script:MsoaHostCache = $null

# Get-MsoaHostInfo — one object per process, built once.
function Get-MsoaHostInfo {
  if ($script:MsoaHostCache) { return $script:MsoaHostCache }

  $info = @{
    IsWindows      = $script:MsoaIsWindows
    Product        = ''
    Edition        = ''
    Release        = ''
    Major          = 0
    Minor          = 0
    Build          = 0
    Ubr            = 0
    Version        = ''
    Arch           = 'unknown'
    ArchRaw        = ''
    IsServer       = $false
    ServicePack    = ''
    Simulated      = $false
  }

  if ($script:MsoaIsWindows) {
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    try {
      $props = Get-ItemProperty -Path $key -ErrorAction Stop
      if ($props.PSObject.Properties['ProductName']) { $info.Product = [string]$props.ProductName }
      if ($props.PSObject.Properties['EditionID']) { $info.Edition = [string]$props.EditionID }
      if ($props.PSObject.Properties['DisplayVersion']) { $info.Release = [string]$props.DisplayVersion }
      elseif ($props.PSObject.Properties['ReleaseId']) { $info.Release = [string]$props.ReleaseId }
      if ($props.PSObject.Properties['CurrentMajorVersionNumber']) { $info.Major = [int]$props.CurrentMajorVersionNumber }
      if ($props.PSObject.Properties['CurrentMinorVersionNumber']) { $info.Minor = [int]$props.CurrentMinorVersionNumber }
      if ($props.PSObject.Properties['CSDVersion']) { $info.ServicePack = [string]$props.CSDVersion }
      # Windows XP, Vista, 7 and 8 have no CurrentMajorVersionNumber: they
      # report "5.1", "6.0", "6.1", "6.2" in CurrentVersion instead.
      if ($props.PSObject.Properties['CurrentVersion'] -and $info.Major -eq 0) {
        $current = @(([string]$props.CurrentVersion) -split '[.]')
        if ($current.Count -ge 1) { $info.Major = [int]($current[0] -replace '[^0-9].*$', '') }
        if ($current.Count -ge 2) { $info.Minor = [int]($current[1] -replace '[^0-9].*$', '') }
      }
      if ($props.PSObject.Properties['CurrentBuildNumber']) { $info.Build = [int]$props.CurrentBuildNumber }
      if ($props.PSObject.Properties['UBR']) { $info.Ubr = [int]$props.UBR }
      if ($props.PSObject.Properties['InstallationType']) {
        $info.IsServer = ([string]$props.InstallationType -match 'Server')
      }
    }
    catch {
      # A registry read that fails is not worth failing the command over; the
      # fields simply stay empty and the report says so.
    }
  }

  $rawArch = $env:PROCESSOR_ARCHITECTURE
  if ($script:MsoaIsWindows -and -not $rawArch) {
    try { $rawArch = [string][System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture }
    catch { $rawArch = (Get-MsoaUnsupportedArch) }
  }
  if (-not $rawArch) { $rawArch = (Get-MsoaUnsupportedArch) }
  $info.ArchRaw = $rawArch
  $info.Arch = ConvertTo-MsoaArchName $rawArch

  # Overrides last: they describe the machine the caller wants MSoA to reason
  # about, and they are the only way to test a Windows 11 answer on a Windows 10
  # runner.
  if ($env:MSOA_OS_PRODUCT) {
    $info.Product = $env:MSOA_OS_PRODUCT
    if (-not $script:MsoaIsWindows) { $info.Simulated = $true }
  }
  if ($env:MSOA_OS_RELEASE) { $info.Release = $env:MSOA_OS_RELEASE }
  if ($env:MSOA_OS_BUILD) {
    $info.Build = [int]($env:MSOA_OS_BUILD -replace '[^0-9].*$', '')
    if (-not $script:MsoaIsWindows) { $info.Simulated = $true }
  }
  if ($env:MSOA_OS_VERSION) {
    $parts = @($env:MSOA_OS_VERSION -split '[.]')
    if ($parts.Count -ge 1) { $info.Major = [int]($parts[0] -replace '[^0-9].*$', '') }
    if ($parts.Count -ge 2) { $info.Minor = [int]($parts[1] -replace '[^0-9].*$', '') }
    if ($parts.Count -ge 3 -and -not $env:MSOA_OS_BUILD) {
      $info.Build = [int]($parts[2] -replace '[^0-9].*$', '')
    }
    if ($parts.Count -ge 4) { $info.Ubr = [int]($parts[3] -replace '[^0-9].*$', '') }
    if (-not $script:MsoaIsWindows) { $info.Simulated = $true }
  }
  if ($env:MSOA_ARCH) {
    $info.ArchRaw = $env:MSOA_ARCH
    $info.Arch = ConvertTo-MsoaArchName $env:MSOA_ARCH
  }

  # Windows 11 still reports "Windows 10" in ProductName: the build number is
  # the only honest source.
  if ($info.Build -ge 22000 -and $info.Product -match 'Windows 10') {
    $info.Product = $info.Product -replace 'Windows 10', 'Windows 11'
  }
  if ($info.Major -eq 0) {
    if ($info.Build -ge 22000) { $info.Major = 10; $info.Minor = 0 }
    elseif ($info.Build -ge 10240) { $info.Major = 10; $info.Minor = 0 }
    elseif ($info.Build -gt 0) {
      # Before Windows 10 the build number still identifies the version, so an
      # XP machine is not described as 6.3.
      if ($info.Build -ge 9600) { $info.Major = 6; $info.Minor = 3 }
      elseif ($info.Build -ge 9200) { $info.Major = 6; $info.Minor = 2 }
      elseif ($info.Build -ge 7600) { $info.Major = 6; $info.Minor = 1 }
      elseif ($info.Build -ge 6000) { $info.Major = 6; $info.Minor = 0 }
      elseif ($info.Build -ge 3790) { $info.Major = 5; $info.Minor = 2 }
      else { $info.Major = 5; $info.Minor = 1 }
    }
  }
  if (-not $info.Product) {
    if ($info.Build -ge 22000) { $info.Product = 'Windows 11' }
    elseif ($info.Build -ge 10240) { $info.Product = 'Windows 10' }
    elseif ($info.Build -gt 0) { $info.Product = 'Windows' }
    else { $info.Product = 'not Windows' }
  }

  $version = ('{0}.{1}.{2}' -f $info.Major, $info.Minor, $info.Build)
  if ($info.Ubr -gt 0) { $version = $version + '.' + $info.Ubr }
  $info.Version = $version

  $script:MsoaHostCache = $info
  return $script:MsoaHostCache
}

function Get-MsoaUnsupportedArch {
  $arch = $env:PROCESSOR_ARCHITECTURE
  if ($arch) { return $arch }
  $arch = $env:HOSTTYPE
  if ($arch) { return $arch }
  return 'unknown'
}

# ConvertTo-MsoaArchName — the names MSoA prints and compares.
function ConvertTo-MsoaArchName {
  param([string]$Raw = '')
  switch -regex ($Raw.Trim().ToLowerInvariant()) {
    '^(amd64|x64|x86_64|intel64)$' { return 'x64' }
    '^(x86|i386|i686|wow64)$' { return 'x86' }
    '^(arm64|aarch64)$' { return 'arm64' }
    '^(arm|armv7|armv7l)$' { return 'arm' }
  }
  return 'unknown'
}

function Get-MsoaHostBuild {
  return (Get-MsoaHostInfo).Build
}

function Get-MsoaHostArch {
  return (Get-MsoaHostInfo).Arch
}

function Get-MsoaHostVersion {
  return (Get-MsoaHostInfo).Version
}

function Get-MsoaHostDescription {
  $info = Get-MsoaHostInfo
  if (-not $info.IsWindows -and -not $info.Simulated) {
    return ('not Windows ({0})' -f [System.Environment]::OSVersion.Platform)
  }
  $label = $info.Product
  if ($info.Release) { $label = $label + ' ' + $info.Release }
  if ($info.ServicePack) { $label = $label + ' ' + $info.ServicePack }
  $text = ('{0} ({1}, {2})' -f $label, $info.Version, $info.Arch)
  if ($info.Simulated) { $text = $text + ' [simulated]' }
  return $text
}

# Test-MsoaWindowsAtLeast <build> — is this machine at least that build?
function Test-MsoaWindowsAtLeast {
  param([int]$Build = 0)
  return ((Get-MsoaHostBuild) -ge $Build)
}

# ---------------------------------------------------------------------------
# build numbers, named
# ---------------------------------------------------------------------------

$script:MsoaBuildTable = $null

function Get-MsoaBuildTable {
  if ($script:MsoaBuildTable) { return $script:MsoaBuildTable }

  $rows = New-Object System.Collections.ArrayList
  $file = ''
  if ($script:MsoaDataDir) { $file = Join-Path $script:MsoaDataDir 'win-builds.tsv' }
  if ($file -and (Test-Path -LiteralPath $file -PathType Leaf)) {
    foreach ($line in (Get-Content -LiteralPath $file)) {
      if (-not $line) { continue }
      if ($line.StartsWith('#')) { continue }
      $cells = $line -split "`t"
      if ($cells.Count -lt 2) { continue }
      $build = 0
      if (-not [int]::TryParse($cells[0].Trim(), [ref]$build)) { continue }
      $family = 'Windows 10'
      if ($cells.Count -ge 3 -and $cells[2].Trim() -eq '11') { $family = 'Windows 11' }
      [void]$rows.Add(@{
          Build  = $build
          Name   = $cells[1].Trim()
          Family = $family
        })
    }
  }
  if ($rows.Count -eq 0) {
    # A checkout without data/ still has to name the builds it knows.
    foreach ($pair in @(
        @(10240, '1507', 'Windows 10'), @(10586, '1511', 'Windows 10'),
        @(14393, '1607', 'Windows 10'), @(15063, '1703', 'Windows 10'),
        @(16299, '1709', 'Windows 10'), @(17134, '1803', 'Windows 10'),
        @(17763, '1809', 'Windows 10'), @(18362, '1903', 'Windows 10'),
        @(18363, '1909', 'Windows 10'), @(19041, '2004', 'Windows 10'),
        @(19042, '20H2', 'Windows 10'), @(19043, '21H1', 'Windows 10'),
        @(19044, '21H2', 'Windows 10'), @(19045, '22H2', 'Windows 10'),
        @(22000, '21H2', 'Windows 11'), @(22621, '22H2', 'Windows 11'),
        @(22631, '23H2', 'Windows 11'), @(26100, '24H2', 'Windows 11'),
        @(26200, '25H2', 'Windows 11'))) {
      [void]$rows.Add(@{ Build = $pair[0]; Name = $pair[1]; Family = $pair[2] })
    }
  }
  # The table keeps the order the file has. Both lookups scan every row and
  # take the nearest one, so no sort is needed — and Sort-Object cannot be
  # trusted with it: Windows PowerShell 5.1 does not expose a hashtable's keys
  # as properties, so -Property Build there does not sort by the build at all.
  $script:MsoaBuildTable = @($rows)
  return , $script:MsoaBuildTable
}

# Get-MsoaBuildName — "22H2" for 19045, the nearest known lower build otherwise.
function Get-MsoaBuildName {
  param([int]$Build = 0)
  if ($Build -le 0) { return '' }
  $table = Get-MsoaBuildTable
  $best = $null
  foreach ($row in $table) {
    if ($row.Build -le $Build) { $best = $row }
  }
  if (-not $best) { return '' }
  if ($best.Build -eq $Build) { return $best.Name }
  return ('{0} (build {1})' -f $best.Name, $Build)
}

# Get-MsoaBuildLabel — "Windows 11 22H2 (10.0.22621)".
function Get-MsoaBuildLabel {
  param([int]$Build = 0)
  if ($Build -le 0) { return 'unknown' }
  # Builds from before Windows 10 predate the release table. They are named by
  # the version a compatibility layer reports and an .exe of that era records:
  # this is what --target 7600 writes back into a PE header.
  switch ($Build) {
    2600 { return 'Windows XP (5.1.2600)' }
    3790 { return 'Windows XP x64 (5.2.3790)' }
    6000 { return 'Windows Vista (6.0.6000)' }
    7600 { return 'Windows 7 (6.1.7600)' }
    9200 { return 'Windows 8 (6.2.9200)' }
    9600 { return 'Windows 8.1 (6.3.9600)' }
  }
  if ($Build -lt 10240) { return ('Windows build {0}' -f $Build) }
  $family = 'Windows 10'
  if ($Build -ge 22000) { $family = 'Windows 11' }
  $table = Get-MsoaBuildTable
  $best = $null
  foreach ($row in $table) {
    if ($row.Build -le $Build) { $best = $row }
  }
  if ($best -and $best.Build -eq $Build) {
    return ('{0} {1} (build {2})' -f $family, $best.Name, $Build)
  }
  return ('{0} build {1}' -f $family, $Build)
}

# ConvertTo-MsoaBuild — "10.0.22000.0" becomes 22000.
function ConvertTo-MsoaBuild {
  param([string]$Version = '')
  $parts = @($Version -split '[.]')
  if ($parts.Count -ge 3) {
    $build = 0
    if ([int]::TryParse(($parts[2] -replace '[^0-9].*$', ''), [ref]$build)) { return $build }
  }
  if ($parts.Count -eq 1) {
    $build = 0
    if ([int]::TryParse(($parts[0] -replace '[^0-9].*$', ''), [ref]$build)) { return $build }
  }
  return 0
}

# ---------------------------------------------------------------------------
# can this binary run on this CPU?
# ---------------------------------------------------------------------------

# Get-MsoaArchVerdict <app arch> — ok, and whether Windows emulates it.
function Get-MsoaArchVerdict {
  param([string]$AppArch = 'unknown')
  $host_ = Get-MsoaHostArch
  $result = @{ Ok = $true; Emulated = $false; Reason = '' }

  if ($AppArch -eq 'unknown' -or $host_ -eq 'unknown') { return $result }
  if ($AppArch -eq $host_) { return $result }
  switch ($host_) {
    'x64' {
      if ($AppArch -eq 'x86') {
        $result.Emulated = $true
        $result.Reason = 'x86 binary, runs under WOW64'
        return $result
      }
      $result.Ok = $false
      $result.Reason = "a $AppArch binary cannot run on an x64 Windows: only x86 is emulated there"
      return $result
    }
    'arm64' {
      if ($AppArch -eq 'x64' -or $AppArch -eq 'x86' -or $AppArch -eq 'arm') {
        $result.Emulated = $true
        $result.Reason = "$AppArch binary, runs under the Windows emulator"
        return $result
      }
    }
    'x86' {
      $result.Ok = $false
      $result.Reason = "a $AppArch binary cannot run on a 32-bit Windows"
      return $result
    }
  }
  return $result
}

# ---------------------------------------------------------------------------
# compatibility layers
# ---------------------------------------------------------------------------

# The version lies Windows itself offers per application. Every one of them
# makes the app see an older Windows than the one running: the shim engine has
# no way to report a newer version, and MSoA does not pretend otherwise.
$script:MsoaLayers = @(
  @{ Name = 'WINXPSP3'; Reports = '5.1.2600'; Note = 'Windows XP SP3' }
  @{ Name = 'WINVISTARTM'; Reports = '6.0.6000'; Note = 'Windows Vista' }
  @{ Name = 'WIN7RTM'; Reports = '6.1.7600'; Note = 'Windows 7' }
  @{ Name = 'WIN8RTM'; Reports = '6.2.9200'; Note = 'Windows 8' }
  @{ Name = 'WIN81RTM'; Reports = '6.3.9600'; Note = 'Windows 8.1' }
  @{ Name = 'WIN10RTM'; Reports = '10.0.10240'; Note = 'Windows 10, first release' }
  @{ Name = 'RUNASINVOKER'; Reports = ''; Note = 'ignore a requested elevation, run as the current user' }
  @{ Name = 'HIGHDPIAWARE'; Reports = ''; Note = 'let Windows scale the window instead of the app' }
  @{ Name = 'DISABLEDXMAXIMIZEDWINDOWEDMODE'; Reports = ''; Note = 'allow a full-screen exclusive window' }
)

function Get-MsoaLayerTable {
  # The comma keeps the table an array even with one entry, which is what a
  # PowerShell 2.0 caller needs to read .Count and [0].
  return , $script:MsoaLayers
}

function Test-MsoaLayerName {
  param([string]$Name = '')
  foreach ($layer in $script:MsoaLayers) {
    if ($layer.Name -ieq $Name) { return $true }
  }
  return $false
}

# Get-MsoaRecommendedLayer <linked OS version> — which lie an app of that
# vintage usually wants. It is a suggestion, not a fact.
function Get-MsoaRecommendedLayer {
  param([string]$LinkedVersion = '')
  $cmp = Compare-MsoaVersion $LinkedVersion '6.0'
  if ($cmp -lt 0) { return 'WINXPSP3' }
  if ((Compare-MsoaVersion $LinkedVersion '6.1') -lt 0) { return 'WINVISTARTM' }
  if ((Compare-MsoaVersion $LinkedVersion '6.2') -lt 0) { return 'WIN7RTM' }
  if ((Compare-MsoaVersion $LinkedVersion '6.3') -lt 0) { return 'WIN8RTM' }
  if ((Compare-MsoaVersion $LinkedVersion '10.0') -lt 0) { return 'WIN81RTM' }
  return 'WIN10RTM'
}

# Get-MsoaSystemDirectory — where the DLLs Windows ships live. The override is
# what makes the dependency check testable away from a Windows machine.
function Get-MsoaSystemDirectory {
  if ($env:MSOA_SYSTEM32) { return $env:MSOA_SYSTEM32 }
  if ($env:SystemRoot) { return (Join-Path $env:SystemRoot 'System32') }
  return ''
}
