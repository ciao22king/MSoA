# MSoA for Windows — analysis: what this app is, what it needs, and whether
# anything stands between it and this Windows.
#
# The model is the same one the macOS side uses:
#
#   * a declared minimum (AppxManifest TargetDeviceFamily MinVersion) is a real
#     gate, because Windows refuses to install the package without it
#   * an unpackaged .exe declares no minimum at all: it decides at runtime, and
#     there is nothing in the file MSoA can lower to change that. Saying so is
#     the honest answer, and the compatibility layer is what makes such an app
#     see the Windows it expects
#   * a CPU architecture with no slice for this machine is not fixable

$script:AN = $null

function New-MsoaAnalysis {
  $script:AN = @{
    Input           = ''
    Path            = ''
    Kind            = 'unknown'
    Name            = ''
    Version         = ''
    Company         = ''
    Description     = ''
    Analyzed        = $false
    Error           = ''
    Pe              = $null
    Manifest        = $null
    ManifestXml     = ''
    ManifestSource  = 'none'
    Msix            = $null
    Arch            = 'unknown'
    ArchOk          = $false
    ArchEmulated    = $false
    ArchReason      = ''
    RequiresBuild   = 0
    RequiresVersion = ''
    RequiresSource  = ''
    LinkedOs        = ''
    Subsystem       = ''
    SubsystemVer    = ''
    IsDotNet        = $false
    IsSigned        = $false
    Libraries       = @()
    Frameworks      = @()
    Advisory        = @()
  }
  return $script:AN
}

function Get-MsoaAnalysis {
  if (-not $script:AN) { return (New-MsoaAnalysis) }
  return $script:AN
}

# Resolve-MsoaInputPath — a path MSoA can read, or a clear reason why not.
function Resolve-MsoaInputPath {
  param([string]$Target = '')
  if (-not $Target) { Stop-Msoa 'this command needs an app: a path to an .exe, .msix, .appx or an unpacked package folder' }
  $path = Resolve-MsoaPath $Target
  if (-not (Test-Path -LiteralPath $path)) {
    Stop-Msoa ("cannot find {0}" -f $Target)
  }
  return $path
}

# Add-MsoaAdvisory — one line of "you should know this" in the report.
function Add-MsoaAdvisory {
  param([string]$Text)
  $an = Get-MsoaAnalysis
  $script:AN.Advisory = @($an.Advisory + $Text)
}

# ---------------------------------------------------------------------------
# dependencies
# ---------------------------------------------------------------------------

# Get-MsoaDependencyStates <imports> <exe path> — present, missing or api-set.
function Get-MsoaDependencyStates {
  param($Imports = @(), [string]$ExePath = '')

  $search = New-Object System.Collections.ArrayList
  $exeDir = Split-Path -Parent $ExePath
  if ($exeDir) { [void]$search.Add($exeDir) }
  $system = Get-MsoaSystemDirectory
  if ($system) {
    [void]$search.Add($system)
    [void]$search.Add((Join-Path $system 'SysWOW64'))
  }
  $root = $env:SystemRoot
  if ($root) {
    [void]$search.Add((Join-Path $root 'SysWOW64'))
    [void]$search.Add((Join-Path $root 'System32'))
  }

  $result = New-Object System.Collections.ArrayList
  foreach ($name in $Imports) {
    if (-not $name) { continue }
    $state = 'missing'
    $where = ''
    if ($name -match '^(api-ms-win-|ext-ms-)') {
      $state = 'api-set'
    }
    else {
      foreach ($dir in $search) {
        if (-not $dir) { continue }
        $candidate = Join-Path $dir $name
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
          $state = 'present'
          $where = $dir
          break
        }
      }
    }
    [void]$result.Add(@{ Name = $name; State = $state; Where = $where })
  }
  return , $result
}

# Get-MsoaImportFunctionCount — how many functions the app imports from a DLL.
# Zero means the import table named the DLL but MSoA could not read further,
# which is what decides whether a stub can be built for it.
function Get-MsoaImportFunctionCount {
  param($Pe = $null, [string]$Name = '')

  if (-not $Pe -or -not $Name) { return 0 }
  foreach ($entry in @($Pe.ImportDetails)) {
    if ($entry -and $entry.Name -ieq $Name) { return @($entry.Functions).Count }
  }
  return 0
}

# Test-MsoaPackageInstalled — is an MSIX framework dependency present? Only
# answerable on Windows, and only as an advisory.
function Test-MsoaPackageInstalled {
  param([string]$Name = '')
  if (-not $script:MsoaIsWindows) { return $null }
  if (-not $Name) { return $null }
  if (-not (Test-MsoaCommand 'Get-AppxPackage')) { return $null }
  try {
    $found = Get-AppxPackage -Name $Name -ErrorAction SilentlyContinue
    return [bool]$found
  }
  catch {
    return $null
  }
}

# ---------------------------------------------------------------------------
# analysis
# ---------------------------------------------------------------------------

# Invoke-MsoaAnalyze <input> — fill the analysis model.
function Invoke-MsoaAnalyze {
  param([Parameter(Mandatory = $true)][string]$Target)

  $an = New-MsoaAnalysis
  $script:AN.Input = $Target
  $path = Resolve-MsoaInputPath $Target
  $script:AN.Path = $path

  if (Test-MsoaMsix $path) {
    Invoke-MsoaAnalyzeMsix $path
    return $script:AN
  }

  $extension = [System.IO.Path]::GetExtension($path).ToLowerInvariant()
  if ($extension -eq '.exe' -or $extension -eq '.dll' -or $extension -eq '.scr' -or $extension -eq '.com') {
    Invoke-MsoaAnalyzeExe $path
    return $script:AN
  }

  $script:AN.Error = ('MSoA translates .exe and .msix/.appx on Windows; {0} is a {1}' -f $path, $extension)
  return $script:AN
}

function Invoke-MsoaAnalyzeExe {
  param([Parameter(Mandatory = $true)][string]$Path)

  $script:AN.Kind = 'exe'
  $script:AN.Name = [System.IO.Path]::GetFileNameWithoutExtension($Path)

  try {
    $version = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
    if ($version) {
      if ($version.FileDescription) { $script:AN.Description = $version.FileDescription }
      if ($version.CompanyName) { $script:AN.Company = $version.CompanyName }
      if ($version.FileVersion) { $script:AN.Version = $version.FileVersion }
      elseif ($version.ProductVersion) { $script:AN.Version = $version.ProductVersion }
      if ($version.ProductName) { $script:AN.Name = $version.ProductName }
    }
  }
  catch {
    # Version resources are optional; the PE header is not.
  }

  $pe = Read-MsoaPeInfo -Path $Path
  $script:AN.Pe = $pe
  if (-not $pe.Valid) {
    $script:AN.Error = ('not a Windows executable: {0}' -f $(if ($pe.Error) { $pe.Error } else { 'unreadable PE header' }))
    return
  }

  $script:AN.Analyzed = $true
  $script:AN.Arch = ConvertTo-MsoaArchName $pe.MachineName
  $script:AN.LinkedOs = $pe.OsVersion
  $script:AN.Subsystem = $pe.SubsystemName
  $script:AN.SubsystemVer = $pe.SubsystemVersion
  $script:AN.IsDotNet = $pe.IsDotNet
  $script:AN.IsSigned = $pe.IsSigned
  $script:AN.ManifestSource = $pe.ManifestSource

  $archVerdict = Get-MsoaArchVerdict $script:AN.Arch
  $script:AN.ArchOk = $archVerdict.Ok
  $script:AN.ArchEmulated = $archVerdict.Emulated
  $script:AN.ArchReason = $archVerdict.Reason

  if ($pe.Manifest) {
    $script:AN.ManifestXml = $pe.Manifest
    $script:AN.Manifest = Get-MsoaManifestInfo $pe.Manifest
  }

  $script:AN.Libraries = Get-MsoaDependencyStates -Imports $pe.Imports -ExePath $Path

  if ($pe.IsSigned) {
    Add-MsoaAdvisory 'the file carries an Authenticode signature: changing a byte invalidates it (Windows still starts the copy, SmartScreen may warn)'
  }
  if ($pe.IsDotNet) {
    Add-MsoaAdvisory 'this is a .NET assembly: the .NET runtime version it was built for has to be installed'
  }
  if ($script:AN.ArchEmulated -and $script:AN.ArchReason) {
    Add-MsoaAdvisory $script:AN.ArchReason
  }

  return
}

function Invoke-MsoaAnalyzeMsix {
  param([Parameter(Mandatory = $true)][string]$Path)

  $script:AN.Kind = 'msix'
  $msix = Get-MsoaMsixInfo -Path $Path
  $script:AN.Msix = $msix
  $script:AN.Name = $msix.DisplayName
  if (-not $script:AN.Name) { $script:AN.Name = $msix.Name }
  if (-not $script:AN.Name) { $script:AN.Name = [System.IO.Path]::GetFileNameWithoutExtension($Path) }
  $script:AN.Version = $msix.Version
  $script:AN.Company = $msix.PublisherDisplay
  $script:AN.Description = $msix.Description
  $script:AN.ManifestXml = $msix.Manifest
  $script:AN.ManifestSource = $msix.ManifestEntry

  if ($msix.Error) {
    $script:AN.Error = $msix.Error
    return
  }

  $script:AN.Analyzed = $true
  $script:AN.Arch = $msix.Arch
  if ($msix.IsBundle -and $msix.Architectures.Count -gt 0) {
    $script:AN.Arch = $msix.Architectures[0]
    $best = $null
    foreach ($candidate in $msix.Architectures) {
      $verdict = Get-MsoaArchVerdict $candidate
      if ($verdict.Ok) { $best = @{ Arch = $candidate; Verdict = $verdict }; break }
    }
    if ($best) {
      $script:AN.Arch = $best.Arch
      $script:AN.ArchOk = $best.Verdict.Ok
      $script:AN.ArchEmulated = $best.Verdict.Emulated
      $script:AN.ArchReason = $best.Verdict.Reason
    }
    else {
      $script:AN.ArchOk = $false
      $script:AN.ArchReason = ('a bundle with no package for {0} (has: {1})' -f (Get-MsoaHostArch), ($msix.Architectures -join ', '))
    }
  }
  else {
    $archVerdict = Get-MsoaArchVerdict $script:AN.Arch
    $script:AN.ArchOk = $archVerdict.Ok
    $script:AN.ArchEmulated = $archVerdict.Emulated
    $script:AN.ArchReason = $archVerdict.Reason
  }

  $script:AN.RequiresBuild = $msix.MinBuild
  $script:AN.RequiresVersion = $msix.MinVersion
  if ($msix.MinVersion) {
    $script:AN.RequiresSource = 'AppxManifest TargetDeviceFamily MinVersion'
  }

  $frameworks = New-Object System.Collections.ArrayList
  foreach ($dependency in $msix.Dependencies) {
    $installed = Test-MsoaPackageInstalled -Name $dependency.Name
    [void]$frameworks.Add(@{
        Name      = $dependency.Name
        Minimum   = $dependency.MinVersion
        Installed = $installed
      })
  }
  $script:AN.Frameworks = @($frameworks)

  foreach ($framework in $frameworks) {
    if ($framework.Installed -eq $false) {
      Add-MsoaAdvisory ('the framework dependency {0} is not installed: the package will refuse to install' -f $framework.Name)
    }
  }
  if ($msix.IsBundle) {
    Add-MsoaAdvisory 'this is a bundle: translate the packages inside it, one at a time'
  }
  if ($script:AN.ArchEmulated -and $script:AN.ArchReason) {
    Add-MsoaAdvisory $script:AN.ArchReason
  }
  return
}

# ---------------------------------------------------------------------------
# verdict
# ---------------------------------------------------------------------------

# Get-MsoaVerdict — one word for the state of this app on this Windows.
function Get-MsoaVerdict {
  $an = Get-MsoaAnalysis
  if (-not $an.Analyzed) { return 'unreadable' }
  if (-not $an.ArchOk) { return 'blocked' }

  $missing = @($an.Libraries | Where-Object { $_.State -eq 'missing' })
  if ($missing.Count -gt 0) { return 'missing-dependencies' }

  if ($an.RequiresBuild -gt 0 -and $an.RequiresBuild -gt (Get-MsoaHostBuild)) {
    return 'translatable'
  }

  if ($an.Kind -eq 'msix') { return 'ready' }
  return 'no-declared-gate'
}

# Get-MsoaGateNeeded — does the declared minimum stand in the way?
function Test-MsoaGateNeeded {
  $an = Get-MsoaAnalysis
  if ($an.RequiresBuild -le 0) { return $false }
  return ($an.RequiresBuild -gt (Get-MsoaHostBuild))
}

function Get-MsoaPlanSteps {
  $an = Get-MsoaAnalysis
  $steps = New-Object System.Collections.ArrayList
  $verdict = Get-MsoaVerdict

  switch ($verdict) {
    'translatable' {
      [void]$steps.Add('translate')
      [void]$steps.Add('install')
    }
    'no-declared-gate' {
      [void]$steps.Add('layer')
    }
    'missing-dependencies' {
      [void]$steps.Add('dependencies')
      [void]$steps.Add('translate')
      [void]$steps.Add('shim')
    }
  }
  return , $steps
}

# Get-MsoaSuggestedCommand — the copy-pasteable next step.
function Get-MsoaSuggestedCommand {
  $an = Get-MsoaAnalysis
  $verdict = Get-MsoaVerdict
  $quoted = Quote-MsoaArg $an.Input

  switch ($verdict) {
    'translatable' { return ('msoa translate {0}' -f $quoted) }
    'missing-dependencies' { return ('msoa inspect {0}' -f $quoted) }
    'no-declared-gate' {
      $layer = Get-MsoaRecommendedLayer $an.LinkedOs
      return ('msoa run {0} --layer {1}' -f $quoted, $layer)
    }
    'blocked' { return '' }
  }
  return ''
}

# Get-MsoaLayerSuggestion — the layer an app of this vintage usually wants.
function Get-MsoaLayerSuggestion {
  $an = Get-MsoaAnalysis
  if ($an.Kind -ne 'exe' -or -not $an.LinkedOs) { return '' }
  return (Get-MsoaRecommendedLayer $an.LinkedOs)
}

# ---------------------------------------------------------------------------
# printing
# ---------------------------------------------------------------------------

function Write-MsoaAnalysis {
  param([switch]$Brief)
  $an = Get-MsoaAnalysis
  $verdict = Get-MsoaVerdict
  $hostInfo = Get-MsoaHostInfo

  if (-not $Brief) {
    Write-MsoaField 'host' (Get-MsoaHostDescription)
    Write-MsoaField 'input' $an.Path
  }
  Write-MsoaField 'name' $an.Name
  if ($an.Version) { Write-MsoaField 'version' $an.Version }
  if ($an.Company) { Write-MsoaField 'publisher' $an.Company }
  Write-MsoaField 'kind' $an.Kind

  if ($an.RequiresBuild -gt 0) {
    Write-MsoaField 'requires' (Get-MsoaBuildLabel $an.RequiresBuild)
    Write-MsoaField 'gate' $an.RequiresSource
  }
  elseif ($an.Kind -eq 'exe') {
    Write-MsoaField 'requires' 'nothing declared (decided at runtime)'
  }
  else {
    Write-MsoaField 'requires' 'unknown'
  }

  if ($an.Kind -eq 'exe') {
    Write-MsoaField 'architectures' $an.Arch
    Write-MsoaField 'linked for' ('Windows {0}' -f $an.LinkedOs)
    Write-MsoaField 'subsystem' ('{0} {1}' -f $an.Subsystem, $an.SubsystemVer)
    if ($an.Manifest) {
      $source = $an.ManifestSource
      Write-MsoaField 'manifest' $source
      if ($an.Manifest.ExecutionLevel) {
        Write-MsoaField 'elevation' $an.Manifest.ExecutionLevel
      }
      if ($an.Manifest.MaxVersionTested) {
        Write-MsoaField 'tested on' $an.Manifest.MaxVersionTested
      }
      if ($an.Manifest.SupportedOsNames.Count -gt 0) {
        Write-MsoaField 'claims support' ($an.Manifest.SupportedOsNames -join ', ')
      }
    }
    else {
      Write-MsoaField 'manifest' 'none'
    }
    if ($an.IsDotNet) { Write-MsoaField 'runtime' '.NET assembly' }
    if ($an.IsSigned) { Write-MsoaField 'signature' 'Authenticode (present)' }
  }
  else {
    Write-MsoaField 'architectures' $an.Arch
    if ($an.Msix.MinVersion) { Write-MsoaField 'minimum' $an.Msix.MinVersion }
    if ($an.Msix.MaxVersionTested) { Write-MsoaField 'tested on' $an.Msix.MaxVersionTested }
    if ($an.Msix.TargetFamily) { Write-MsoaField 'device family' $an.Msix.TargetFamily }
  }

  Write-MsoaField 'verdict' $verdict

  if (-not $an.ArchOk -and $an.ArchReason) {
    Write-MsoaLine ''
    Write-MsoaWarn $an.ArchReason
  }

  $missing = @($an.Libraries | Where-Object { $_.State -eq 'missing' })
  if ($missing.Count -gt 0) {
    Write-MsoaLine ''
    Write-MsoaLine '  DLLs the loader needs and MSoA cannot find:'
    foreach ($item in $missing) {
      $functions = Get-MsoaImportFunctionCount -Pe $an.Pe -Name $item.Name
      if ($functions -gt 0) {
        Write-MsoaLine ('    - {0}  ({1} imported function(s))' -f $item.Name, $functions)
      }
      else {
        Write-MsoaLine ('    - {0}' -f $item.Name)
      }
    }
    # The same sentence macOS prints for a framework the shim covers: the gate
    # is open (the app can be made to start), but there is no implementation, so
    # every import answers with a zero.
    Write-MsoaLine ''
    foreach ($item in $missing) {
      Write-MsoaLine ('  Gate open, API absent: {0} — no implementation, every import returns zero.' -f $item.Name)
    }
  }

  if ($an.Advisory.Count -gt 0) {
    Write-MsoaLine ''
    Write-MsoaLine '  compatibility notes:'
    foreach ($note in $an.Advisory) {
      Write-MsoaLine ('    - {0}' -f $note)
    }
  }
  return $verdict
}

function Write-MsoaAnalysisRecommendation {
  $an = Get-MsoaAnalysis
  $verdict = Get-MsoaVerdict
  $command = Get-MsoaSuggestedCommand
  $quoted = Quote-MsoaArg $an.Input

  switch ($verdict) {
    'ready' {
      Write-MsoaLine '  Nothing to do: Windows accepts this package as it is.'
    }
    'translatable' {
      Write-MsoaLine ('  The package asks for {0}; this PC is {1}.' -f (Get-MsoaBuildLabel $an.RequiresBuild), (Get-MsoaBuildLabel (Get-MsoaHostBuild)))
      Write-MsoaLine '  Lowering TargetDeviceFamily MinVersion is the one gate MSoA can remove here.'
    }
    'missing-dependencies' {
      Write-MsoaLine '  DLLs the loader needs are missing; no gate can fix that.'
      Write-MsoaLine '  Install the runtime those DLLs belong to (usually the Visual C++ redistributable).'
      Write-MsoaLine '  Or start the app anyway, with every missing function answered by a NULL stub:'
      Write-MsoaLine ('      msoa shim {0}' -f $quoted)
    }
    'blocked' {
      Write-MsoaLine ('  The binary has no code for {0}; translation cannot fix that.' -f (Get-MsoaHostArch))
    }
    'no-declared-gate' {
      Write-MsoaLine '  An unpackaged .exe declares no minimum Windows, so MSoA cannot read a'
      Write-MsoaLine '  gate out of it. If it refuses to start or complains about the version,'
      Write-MsoaLine ('  the compatibility layer {0} is what makes it see the Windows it expects.' -f (Get-MsoaLayerSuggestion))
    }
    default {
      Write-MsoaLine '  The input could not be read; is it a complete .exe or .msix?'
    }
  }
  if ($command) {
    Write-MsoaLine ''
    Write-MsoaLine ('  next: {0}' -f $command)
  }
}

# ---------------------------------------------------------------------------
# commands
# ---------------------------------------------------------------------------

function Invoke-MsoaScan {
  param([string[]]$Arguments = @())
  $input = ''
  foreach ($argument in $Arguments) {
    if ($argument -match '^-') { Stop-Msoa ("scan: unknown option: {0}" -f $argument) }
    if ($input) { Stop-Msoa 'scan takes one input at a time' }
    $input = $argument
  }
  if (-not $input) { Stop-Msoa 'usage: msoa scan <app.exe|package.msix>' }
  Assert-MsoaWindows 'msoa scan'

  Write-MsoaHeading 'MSoA scan'
  [void](Invoke-MsoaAnalyze $input)
  $an = Get-MsoaAnalysis
  if ($an.Error) {
    Write-MsoaWarn $an.Error
    return 1
  }
  [void](Write-MsoaAnalysis)
  Write-MsoaLine ''
  Write-MsoaAnalysisRecommendation
  return 0
}

function Invoke-MsoaInspect {
  param([string[]]$Arguments = @())
  $input = ''
  foreach ($argument in $Arguments) {
    if ($argument -match '^-') { Stop-Msoa ("inspect: unknown option: {0}" -f $argument) }
    if ($input) { Stop-Msoa 'inspect takes one input at a time' }
    $input = $argument
  }
  if (-not $input) { Stop-Msoa 'usage: msoa inspect <app.exe|package.msix>' }
  Assert-MsoaWindows 'msoa inspect'

  Write-MsoaHeading 'MSoA inspect'
  [void](Invoke-MsoaAnalyze $input)
  $an = Get-MsoaAnalysis
  if ($an.Error) {
    Write-MsoaWarn $an.Error
    return 1
  }
  [void](Write-MsoaAnalysis)

  if ($an.Kind -eq 'exe' -and $an.Pe) {
    Write-MsoaStep 'header'
    Write-MsoaField 'machine' ('{0} (0x{1:x4})' -f $an.Pe.MachineName, $an.Pe.Machine)
    Write-MsoaField 'format' $(if ($an.Pe.Is64Bit) { 'PE32+' } else { 'PE32' })
    Write-MsoaField 'os version' $an.Pe.OsVersion
    Write-MsoaField 'image version' $an.Pe.ImageVersion
    Write-MsoaField 'subsystem' ('{0} {1}' -f $an.Pe.SubsystemName, $an.Pe.SubsystemVersion)
    Write-MsoaField 'checksum' ('0x{0:x8}' -f $an.Pe.Checksum)
    Write-MsoaField 'size' ('{0} bytes' -f $an.Pe.Size)
    Write-MsoaField 'sections' $an.Pe.Sections.Count

    Write-MsoaStep 'imports'
    if ($an.Libraries.Count -eq 0) {
      Write-MsoaNote 'no import table (or none readable)'
    }
    else {
      foreach ($item in $an.Libraries) {
        switch ($item.State) {
          'present' { Write-MsoaOk ('{0}  ({1})' -f $item.Name, $item.Where) }
          'api-set' { Write-MsoaNote ('{0}  (API set, always present)' -f $item.Name) }
          'missing' { Write-MsoaWarn ('{0}  MISSING' -f $item.Name) }
        }
      }
    }

    [void](Write-MsoaShimState -ExePath $an.Path)

    if ($an.Manifest) {
      Write-MsoaStep 'manifest'
      Write-MsoaField 'source' $an.ManifestSource
      if ($an.Manifest.Identity) { Write-MsoaField 'identity' $an.Manifest.Identity }
      if ($an.Manifest.Version) { Write-MsoaField 'assembly version' $an.Manifest.Version }
      if ($an.Manifest.ExecutionLevel) { Write-MsoaField 'elevation' $an.Manifest.ExecutionLevel }
      if ($an.Manifest.DpiAware) { Write-MsoaField 'dpi aware' $an.Manifest.DpiAware }
      if ($an.Manifest.LongPathAware) { Write-MsoaField 'long paths' $an.Manifest.LongPathAware }
      if ($an.Manifest.MaxVersionTested) { Write-MsoaField 'tested on' $an.Manifest.MaxVersionTested }
      foreach ($name in $an.Manifest.SupportedOsNames) {
        Write-MsoaNote ('claims support: {0}' -f $name)
      }
    }
  }

  if ($an.Kind -eq 'msix' -and $an.Msix) {
    Write-MsoaStep 'package'
    Write-MsoaField 'identity' $an.Msix.Name
    Write-MsoaField 'publisher' $an.Msix.Publisher
    Write-MsoaField 'family' $an.Msix.TargetFamily
    Write-MsoaField 'minimum' $an.Msix.MinVersion
    Write-MsoaField 'architecture' $an.Msix.Arch
    if ($an.Msix.Applications.Count -gt 0) {
      foreach ($application in $an.Msix.Applications) {
        Write-MsoaField 'application' ('{0} -> {1}' -f $application.Id, $application.Executable)
      }
    }
    if ($an.Frameworks.Count -gt 0) {
      Write-MsoaStep 'framework dependencies'
      foreach ($framework in $an.Frameworks) {
        $state = 'not checked'
        if ($framework.Installed -eq $true) { $state = 'installed' }
        if ($framework.Installed -eq $false) { $state = 'NOT INSTALLED' }
        Write-MsoaLine ('    {0} >= {1}  ({2})' -f $framework.Name, $framework.Minimum, $state)
      }
    }
  }

  Write-MsoaLine ''
  Write-MsoaAnalysisRecommendation
  return 0
}

function Invoke-MsoaCompat {
  param([string[]]$Arguments = @())
  $input = ''
  $asJson = $false
  foreach ($argument in $Arguments) {
    if ($argument -eq '--json') { $asJson = $true; continue }
    if ($argument -match '^-') {
      Stop-Msoa ("compat: unknown option: {0} (see: msoa help compat)" -f $argument)
    }
    if ($input) { Stop-Msoa 'compat takes one input at a time' }
    $input = $argument
  }
  if (-not $input) { Stop-Msoa 'usage: msoa compat <app.exe|package.msix> [--json]' }

  [void](Invoke-MsoaAnalyze $input)
  $an = Get-MsoaAnalysis
  if (-not $an.Analyzed) {
    if ($asJson) {
      Write-MsoaLine (ConvertTo-MsoaJson (New-MsoaCompatJson 'unreadable'))
      return 1
    }
    Stop-Msoa ('not a readable app: {0} ({1})' -f $input, $an.Error)
  }

  $verdict = Get-MsoaVerdict
  if ($asJson) {
    Write-MsoaLine (ConvertTo-MsoaJson (New-MsoaCompatJson $verdict))
    return 0
  }

  Write-MsoaHeading 'MSoA compat'
  Write-MsoaField 'host' (Get-MsoaHostDescription)
  Write-MsoaField 'input' $an.Path
  Write-MsoaField 'name' $an.Name
  if ($an.Version) { Write-MsoaField 'version' $an.Version }

  Write-MsoaStep 'plan'
  if ($an.ArchOk) {
    Write-MsoaOk ('architecture: {0} runs on {1}' -f $an.Arch, (Get-MsoaHostArch))
    if ($an.ArchReason) { Write-MsoaNote $an.ArchReason }
  }
  else {
    Write-MsoaWarn $an.ArchReason
  }

  if (Test-MsoaGateNeeded) {
    Write-MsoaWarn ('the package asks for {0}, this PC is {1}' -f (Get-MsoaBuildLabel $an.RequiresBuild), (Get-MsoaBuildLabel (Get-MsoaHostBuild)))
    Write-MsoaNote 'translation lowers TargetDeviceFamily MinVersion to this PC'
  }
  else {
    Write-MsoaOk ('declared minimum: {0}' -f $(if ($an.RequiresBuild -gt 0) { Get-MsoaBuildLabel $an.RequiresBuild } else { 'none (an .exe decides at runtime)' }))
  }

  $missing = @($an.Libraries | Where-Object { $_.State -eq 'missing' })
  if ($missing.Count -gt 0) {
    foreach ($item in $missing) {
      $functions = Get-MsoaImportFunctionCount -Pe $an.Pe -Name $item.Name
      if ($functions -gt 0) {
        Write-MsoaWarn ('{0} — MISSING ({1} function(s) imported), install the runtime or use the shim' -f $item.Name, $functions)
      }
      else {
        Write-MsoaWarn ('{0} — MISSING, install the runtime it belongs to' -f $item.Name)
      }
    }
    Write-MsoaNote ('or start it anyway with NULL stubs: msoa shim ' + (Quote-MsoaArg $an.Path))
  }
  else {
    if ($an.Kind -eq 'exe' -and $an.Libraries.Count -gt 0) {
      Write-MsoaOk ('every imported DLL is present ({0} checked)' -f $an.Libraries.Count)
    }
  }

  if ($an.Kind -eq 'exe') {
    $layer = Get-MsoaLayerSuggestion
    if ($layer) {
      Write-MsoaOk ('compatibility layer for a binary linked for Windows {0}: {1}' -f $an.LinkedOs, $layer)
      Write-MsoaNote ('the layer makes the app see Windows {0}; see: msoa help layer' -f (Get-MsoaLayerReports $layer))
    }
  }

  Write-MsoaStep 'verdict'
  Write-MsoaField 'state' $verdict
  Write-MsoaAnalysisRecommendation

  $steps = Get-MsoaPlanSteps
  if ($steps.Count -gt 0) {
    Write-MsoaLine ''
    Write-MsoaField 'plan' ($steps -join ', ')
  }
  return 0
}

# New-MsoaCompatJson — schema 1, the same shape the macOS side prints.
function New-MsoaCompatJson {
  param([string]$Verdict = 'unreadable')

  $an = Get-MsoaAnalysis
  $hostInfo = Get-MsoaHostInfo
  $libraries = New-Object System.Collections.ArrayList
  foreach ($item in $an.Libraries) {
    [void]$libraries.Add(@{
        name      = $item.Name
        state     = $item.State
        functions = (Get-MsoaImportFunctionCount -Pe $an.Pe -Name $item.Name)
        shim      = ($item.State -eq 'missing')
      })
  }
  $frameworks = New-Object System.Collections.ArrayList
  foreach ($item in $an.Frameworks) {
    [void]$frameworks.Add(@{ name = $item.Name; minimum = $item.Minimum; present = $item.Installed })
  }
  $layers = New-Object System.Collections.ArrayList
  if ($an.Kind -eq 'exe') {
    $suggested = Get-MsoaLayerSuggestion
    foreach ($layer in (Get-MsoaLayerTable)) {
      $recommended = [bool]($suggested -and $layer.Name -ieq $suggested)
      if ($layer.Name -match '^(WIN)') {
        [void]$layers.Add(@{
            name        = $layer.Name
            reports     = $layer.Reports
            note        = $layer.Note
            recommended = $recommended
          })
      }
    }
  }

  $plan = New-Object System.Collections.ArrayList
  foreach ($step in (Get-MsoaPlanSteps)) { [void]$plan.Add($step) }

  # A manifest's claim is a list even when it holds one name. Written into the
  # document inside $( ), the subexpression unrolled it: one claim came out as a
  # string and none came out as null, while the schema and every reader expect
  # an array. It is collected here and handed over whole.
  $supportedOs = New-Object System.Collections.ArrayList
  if ($an.Manifest) {
    foreach ($label in @($an.Manifest.SupportedOsNames)) {
      if ($label) { [void]$supportedOs.Add([string]$label) }
    }
  }

  $document = @{
    schema       = 1
    generator    = ('msoa {0}' -f $script:MsoaVersion)
    app          = $an.Path
    name         = $an.Name
    version      = $an.Version
    kind         = $an.Kind
    host         = @{
      os      = $hostInfo.Product
      version = $hostInfo.Version
      build   = $hostInfo.Build
      arch    = $hostInfo.Arch
    }
    requires     = @{
      build   = $an.RequiresBuild
      version = $an.RequiresVersion
      source  = $an.RequiresSource
      label   = $(if ($an.RequiresBuild -gt 0) { Get-MsoaBuildLabel $an.RequiresBuild } else { '' })
    }
    architectures = $an.Arch
    architecture = @{
      ok       = $an.ArchOk
      emulated = $an.ArchEmulated
      reason   = $an.ArchReason
    }
    gate         = @{
      needsPatch    = (Test-MsoaGateNeeded)
      requiredBuild = $an.RequiresBuild
      hostBuild     = $hostInfo.Build
    }
    manifest     = @{
      source           = $an.ManifestSource
      executionLevel   = $(if ($an.Manifest) { $an.Manifest.ExecutionLevel } else { '' })
      maxVersionTested = $(if ($an.Manifest) { $an.Manifest.MaxVersionTested } else { '' })
      supportedOs      = @($supportedOs)
    }
    pe           = @{
      machine          = $(if ($an.Pe) { $an.Pe.MachineName } else { '' })
      subsystem        = $(if ($an.Pe) { $an.Pe.SubsystemName } else { '' })
      osVersion        = $(if ($an.Pe) { $an.Pe.OsVersion } else { '' })
      subsystemVersion = $(if ($an.Pe) { $an.Pe.SubsystemVersion } else { '' })
      dotnet           = $an.IsDotNet
      signed           = $an.IsSigned
    }
    frameworks   = @($frameworks)
    libraries    = @($libraries)
    compatibility = @{ layers = @($layers) }
    advisory     = @($an.Advisory)
    verdict      = $Verdict
    plan         = @($plan)
    command      = (Get-MsoaSuggestedCommand)
  }
  return $document
}

# Get-MsoaLayerReports — what a layer tells the app it is running on.
function Get-MsoaLayerReports {
  param([string]$Name = '')
  foreach ($layer in (Get-MsoaLayerTable)) {
    if ($layer.Name -ieq $Name) { return $layer.Reports }
  }
  return ''
}
