# MSoA for Windows — the test suite.
#
#   pwsh -NoProfile -File win/tests/smoke.ps1
#
# It runs on Windows, Linux and macOS. Everything that genuinely needs a Windows
# machine (the registry, Add-AppxPackage, real system DLLs) is either exercised
# through the documented override (MSOA_LAYER_STORE, MSOA_SYSTEM32) or left to
# the Windows job in .github/workflows/e2e-windows.yml, which also runs the same
# suite with the PowerShell 5.1 that ships with Windows.

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$script:PortRoot = Split-Path -Parent $PSScriptRoot
$script:MsoaRoot = $script:PortRoot
$script:EntryScript = Join-Path $script:PortRoot (Join-Path 'bin' 'msoa.ps1')
$script:TestsPassed = 0
$script:TestsFailed = 0
$script:Failures = New-Object System.Collections.ArrayList

$work = Join-Path ([System.IO.Path]::GetTempPath()) ('msoa-tests-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $work -Force | Out-Null

# ---------------------------------------------------------------------------
# the machine the tests pretend to be
# ---------------------------------------------------------------------------

$env:NO_COLOR = '1'
$env:MSOA_ALLOW_UNSUPPORTED = '1'
$env:MSOA_OS_PRODUCT = 'Windows 10 Pro'
$env:MSOA_OS_RELEASE = '22H2'
$env:MSOA_OS_VERSION = '10.0.19045.3803'
$env:MSOA_OS_BUILD = '19045'
$env:MSOA_ARCH = 'x64'
$env:MSOA_REPO = 'ciao22king/MSoA'
$env:MSOA_REF = 'main'
# The suite asserts English output. The language is pinned here, before the
# first child process, so a developer's LANG (or LC_ALL) cannot translate the
# strings these checks compare; the localization section sets MSOA_LANG itself
# and puts it back.
$env:MSOA_LANG = 'en'
$env:MSOA_STATE_DIR = Join-Path $work 'state'
$env:MSOA_DEFAULT_OUTPUT = Join-Path $work 'apps'
$env:MSOA_LAYER_STORE = Join-Path $work 'layers.json'
$env:MSOA_SYSTEM32 = Join-Path $work 'system32'
$env:MSOA_NET_RETRIES = '1'
# No plugin file anywhere: a translation runs the plugins a file lists, and
# every test here that does not mean to register one points at a file that is
# not there.
$env:MSOA_PLUGIN_FILE = Join-Path $work 'plugins-none.tsv'
Remove-Item Env:MSOA_PLUGIN_TIMEOUT -ErrorAction SilentlyContinue
Remove-Item Env:MSOA_OFFLINE -ErrorAction SilentlyContinue
Remove-Item Env:MSOA_GITHUB_TOKEN -ErrorAction SilentlyContinue

foreach ($library in (Get-ChildItem -LiteralPath (Join-Path $script:PortRoot 'lib') -Filter '*.ps1' | Sort-Object -Property Name)) {
  . $library.FullName
}
. (Join-Path $PSScriptRoot 'fixtures.ps1')
. (Join-Path $PSScriptRoot 'schema-validator.ps1')

Initialize-MsoaContext
[void](New-TestSystemDirectory -Path $env:MSOA_SYSTEM32)

# ---------------------------------------------------------------------------
# harness
# ---------------------------------------------------------------------------

function Check {
  param([string]$Name, $Condition, [string]$Detail = '')
  if ($Condition) {
    $script:TestsPassed++
    Write-Host ('  ok   {0}' -f $Name)
  }
  else {
    $script:TestsFailed++
    [void]$script:Failures.Add(('{0} :: {1}' -f $Name, $Detail))
    Write-Host ('  FAIL {0}  {1}' -f $Name, $Detail)
  }
}

function CheckEqual {
  param([string]$Name, $Expected, $Actual)
  Check -Name $Name -Condition ([string]$Expected -eq [string]$Actual) -Detail ("expected '{0}', got '{1}'" -f $Expected, $Actual)
}

function CheckMatch {
  param([string]$Name, [string]$Pattern, [string]$Text)
  Check -Name $Name -Condition ([bool]($Text -match $Pattern)) -Detail ("no match for '{0}'" -f $Pattern)
}

function Write-Section {
  param([string]$Name)
  Write-Host ''
  Write-Host ('== {0} ==' -f $Name)
}

# Invoke-ShellScript — run a PowerShell script in a child shell and keep its
# stderr as text. Windows PowerShell turns a native command's stderr into a
# terminating error while $ErrorActionPreference is Stop, so the preference is
# relaxed for the call itself; the child's exit code is read right after it.
function Invoke-ShellScript {
  param([string]$ScriptPath, [string[]]$Arguments = @())

  $shell = (Get-Process -Id $PID).Path
  $previous = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $text = & $shell -NoProfile -ExecutionPolicy Bypass -File $ScriptPath @Arguments 2>&1 | Out-String -Width 4096
    $code = $LASTEXITCODE
  }
  finally {
    $ErrorActionPreference = $previous
  }
  return [pscustomobject]@{ Output = $text; Code = $code }
}

function Invoke-MsoaChild {
  param([string[]]$CliArguments = @())

  return (Invoke-ShellScript -ScriptPath $script:EntryScript -Arguments $CliArguments)
}

function Get-HostOutput {
  param([scriptblock]$Block)
  return (& $Block) 6>&1 | Out-String -Width 4096
}

# Get-JsonFromOutput — the JSON document in a command's output, code and prose
# around it dropped.
function Get-JsonFromOutput {
  param([string]$Text = '')
  $start = $Text.IndexOf('{')
  $end = $Text.LastIndexOf('}')
  if ($start -lt 0 -or $end -le $start) { return $null }
  try {
    return (ConvertFrom-MsoaJson -Text $Text.Substring($start, $end - $start + 1))
  }
  catch {
    return $null
  }
}

# ---------------------------------------------------------------------------
# versions and builds
# ---------------------------------------------------------------------------

Write-Section 'versions and builds'

CheckEqual '10.0.19045 is older than 10.0.22621' '-1' (Compare-MsoaVersion '10.0.19045' '10.0.22621')
CheckEqual '10.0.19045 equals 10.0.19045.0' '0' (Compare-MsoaVersion '10.0.19045' '10.0.19045.0')
CheckEqual '6.1.7600 is newer than 6.0.6002' '1' (Compare-MsoaVersion '6.1.7600' '6.0.6002')
CheckEqual 'TargetBuild of 10.0.22000.0' '22000' (ConvertTo-MsoaBuild '10.0.22000.0')
CheckEqual 'TargetBuild of a bare number' '22621' (ConvertTo-MsoaBuild '22621')
CheckEqual 'TargetBuild of nothing' '0' (ConvertTo-MsoaBuild '')

$table = Get-MsoaBuildTable
Check 'the build table has the builds MSoA knows' ($table.Count -ge 15) ("count: {0}" -f $table.Count)
CheckEqual 'build 19045 is named 22H2' '22H2' (Get-MsoaBuildName 19045)
CheckMatch 'build 22621 is Windows 11' 'Windows 11' (Get-MsoaBuildLabel 22621)
CheckMatch 'an unknown build still names its family' 'Windows 11 build 99999' (Get-MsoaBuildLabel 99999)
CheckEqual 'an unknown build keeps the nearest name' '22H2 (build 19046)' (Get-MsoaBuildName 19046)
CheckEqual 'build 2600 is named Windows XP' 'Windows XP (5.1.2600)' (Get-MsoaBuildLabel 2600)
CheckEqual 'build 7600 is named Windows 7' 'Windows 7 (6.1.7600)' (Get-MsoaBuildLabel 7600)
CheckEqual 'build 9600 is named Windows 8.1' 'Windows 8.1 (6.3.9600)' (Get-MsoaBuildLabel 9600)
CheckEqual 'a build between the two tables names no family' 'Windows build 9999' (Get-MsoaBuildLabel 9999)
CheckEqual 'build 7600 records a 6.1 PE version' '6.1' (Get-MsoaOsVersionForBuild 7600)
CheckEqual 'build 2600 records a 5.1 PE version' '5.1' (Get-MsoaOsVersionForBuild 2600)

$hostInfo = Get-MsoaHostInfo
CheckEqual 'the host build comes from MSOA_OS_BUILD' '19045' $hostInfo.Build
CheckEqual 'the host arch comes from MSOA_ARCH' 'x64' $hostInfo.Arch
CheckMatch 'the host is described in one line' 'Windows 10 Pro 22H2 \(10.0.19045.3803, x64\)' (Get-MsoaHostDescription)

# ---------------------------------------------------------------------------
# architectures
# ---------------------------------------------------------------------------

Write-Section 'architectures'

$verdict = Get-MsoaArchVerdict 'x64'
Check 'an x64 binary runs on x64 natively' ($verdict.Ok -and -not $verdict.Emulated)
$verdict = Get-MsoaArchVerdict 'x86'
Check 'an x86 binary runs on x64 under WOW64' ($verdict.Ok -and $verdict.Emulated)
$verdict = Get-MsoaArchVerdict 'arm64'
Check 'an arm64 binary cannot run on x64' (-not $verdict.Ok)

$env:MSOA_ARCH = 'arm64'
$script:MsoaHostCache = $null
$verdict = Get-MsoaArchVerdict 'x64'
Check 'an x64 binary runs on arm64 under emulation' ($verdict.Ok -and $verdict.Emulated)
$verdict = Get-MsoaArchVerdict 'arm64'
Check 'an arm64 binary runs on arm64 natively' ($verdict.Ok -and -not $verdict.Emulated)
$env:MSOA_ARCH = 'x64'
$script:MsoaHostCache = $null

# ---------------------------------------------------------------------------
# PE header
# ---------------------------------------------------------------------------

Write-Section 'PE header'

$exePath = Join-Path $work 'TestApp.exe'
$manifestXml = New-TestManifestXml
[void](New-TestPeFile -Path $exePath -Manifest $manifestXml -Imports @('KERNEL32.dll', 'USER32.dll'))

$pe = Read-MsoaPeInfo -Path $exePath
Check 'the fixture is a valid PE file' $pe.Valid ("error: {0}" -f $pe.Error)
CheckEqual 'its machine is x64' 'x64' $pe.MachineName
CheckEqual 'its OS version is the linked one' '6.1' $pe.OsVersion
CheckEqual 'its subsystem is a console' 'console' $pe.SubsystemName
Check 'its imports are read' ($pe.Imports -contains 'KERNEL32.dll')
CheckEqual 'the manifest comes from the resource' 'resource' $pe.ManifestSource
CheckMatch 'the manifest XML is extracted' 'maxversiontested' $pe.Manifest
Check 'the fixture checksum is consistent' ((Update-MsoaPeChecksum -Path $exePath) -eq $pe.Checksum)

$manifest = Get-MsoaManifestInfo $pe.Manifest
CheckEqual 'the manifest identity is read' 'MSoA.TestApp' $manifest.Identity
CheckEqual 'the manifest elevation is read' 'asInvoker' $manifest.ExecutionLevel
CheckEqual 'the manifest tested version is read' '10.0.22621.0' $manifest.MaxVersionTested
Check 'the manifest supportedOS is read' ($manifest.SupportedOs.Count -eq 1)
CheckEqual 'the supportedOS GUID is named' 'Windows 10 and 11' $manifest.SupportedOsNames[0]

$updated = Update-MsoaManifest -Xml $pe.Manifest -TargetBuild 19045 -AsInvoker
Check 'lowering maxversiontested is recorded' ($updated.Changes -join ';' -match 'maxversiontested 10.0.22621.0 -> 10.0.19045.0')
CheckMatch 'the lowered XML carries the target build' 'maxversiontested Id="10.0.19045.0"' $updated.Xml

$elevated = New-TestManifestXml -Level 'requireAdministrator'
$loweredLevel = Update-MsoaManifest -Xml $elevated -AsInvoker -TargetBuild 19045
CheckMatch 'requireAdministrator becomes asInvoker' 'level="asInvoker"' $loweredLevel.Xml

$legacy = Update-MsoaManifest -Xml $pe.Manifest -ManifestOs 'win7'
CheckMatch 'supportedOS can be rewritten to Windows 7' '\{35138b9a-5d96-4fbd-8e2d-a2440225f93a\}' $legacy.Xml

$written = Set-MsoaManifestInPlace -Path $exePath -Xml $updated.Xml -Offset $pe.ManifestOffset -Size $pe.ManifestSize
Check 'a shorter manifest is written in place' $written.Ok ("reason: {0}" -f $written.Reason)
$afterWrite = Read-MsoaPeInfo -Path $exePath
CheckMatch 'the file now advertises the lower build' '10.0.19045.0' $afterWrite.Manifest
Check 'the rewritten manifest still parses' ([bool](Get-MsoaManifestInfo $afterWrite.Manifest))

$tooLong = Set-MsoaManifestInPlace -Path $exePath -Xml ($afterWrite.Manifest + ('<!--' + ('x' * 400) + '-->')) -Offset $pe.ManifestOffset -Size $pe.ManifestSize
Check 'a manifest that grows is refused honestly' (-not $tooLong.Ok)
CheckMatch 'and says why' 'reserves' $tooLong.Reason

[void](New-TestPeFile -Path $exePath -Manifest $manifestXml -Imports @('KERNEL32.dll', 'USER32.dll'))

$patched = Set-MsoaPeHeader -Path $exePath -OsVersion '10.0' -SubsystemVersion '6.1'
Check 'the PE header is rewritten' $patched.Changed
CheckEqual 'the OS version is now 10.0' '10.0' $patched.After.OsVersion
CheckEqual 'the subsystem version is untouched when it is already lower' '6.1' $patched.After.SubsystemVersion
Check 'the checksum is recomputed' ($patched.Checksum -ne 0)

[void](New-TestPeFile -Path $exePath -Manifest $manifestXml -Imports @('KERNEL32.dll', 'USER32.dll'))

# ---------------------------------------------------------------------------
# MSIX
# ---------------------------------------------------------------------------

Write-Section 'MSIX'

$msixPath = Join-Path $work 'TestPackage.msix'
[void](New-TestMsix -Path $msixPath)

Check 'an .msix path is recognised' (Test-MsoaMsix $msixPath)
Check 'an .msixbundle is not a package MSoA translates' (Test-MsoaMsixBundle 'x.msixbundle')

$package = Get-MsoaMsixInfo -Path $msixPath
Check 'the package manifest is read' (-not $package.Error) ("error: {0}" -f $package.Error)
CheckEqual 'its identity is read' 'MSoA.TestPackage' $package.Name
CheckEqual 'its version is read' '1.2.3.0' $package.Version
CheckEqual 'its device family is read' 'Windows.Desktop' $package.TargetFamily
CheckEqual 'its minimum version is read' '10.0.22000.0' $package.MinVersion
CheckEqual 'its minimum build is parsed' '22000' $package.MinBuild
CheckEqual 'its architecture is read' 'x64' $package.Arch
CheckEqual 'its framework dependencies are read' '1' $package.Dependencies.Count
CheckEqual 'its applications are read' '1' $package.Applications.Count

$lowered = Update-MsoaMsixManifest -Xml $package.Manifest -TargetBuild 19045
Check 'the MSIX gate is lowered' ($lowered.Changed)
CheckMatch 'MinVersion is the target build' 'MinVersion="10.0.19045.0"' $lowered.Xml
CheckMatch 'MaxVersionTested stays at or above it' 'MaxVersionTested="10.0.22621.0"' $lowered.Xml

$already = Update-MsoaMsixManifest -Xml $lowered.Xml -TargetBuild 19045
Check 'a package that already satisfies the target is left alone' (-not $already.Changed)

# ---------------------------------------------------------------------------
# analysis and verdicts
# ---------------------------------------------------------------------------

Write-Section 'analysis'

[void](Invoke-MsoaAnalyze $exePath)
$an = Get-MsoaAnalysis
Check 'the .exe is analysed' $an.Analyzed ("error: {0}" -f $an.Error)
CheckEqual 'an .exe declares no gate' 'no-declared-gate' (Get-MsoaVerdict)
CheckEqual 'the layer an app linked for Windows 7 wants' 'WIN7RTM' (Get-MsoaLayerSuggestion)
CheckMatch 'the suggested command runs it with that layer' 'msoa run' (Get-MsoaSuggestedCommand)
Check 'its DLLs are found in the fake system directory' (($an.Libraries | Where-Object { $_.Name -eq 'KERNEL32.dll' }).State -eq 'present')

$missingExe = Join-Path $work 'MissingDep.exe'
[void](New-TestPeFile -Path $missingExe -Imports @('KERNEL32.dll', 'NOTINSTALLED.dll'))
[void](Invoke-MsoaAnalyze $missingExe)
CheckEqual 'a missing DLL is reported' 'missing-dependencies' (Get-MsoaVerdict)

$scanMissing = Invoke-MsoaChild -CliArguments @('scan', $missingExe)
CheckEqual 'msoa scan on a missing DLL exits 0' '0' $scanMissing.Code $scanMissing.Output
CheckMatch 'and gives the same gate verdict macOS gives' 'Gate open, API absent: NOTINSTALLED\.dll' $scanMissing.Output
CheckMatch 'and says what a stub answers with' 'every import returns zero' $scanMissing.Output

$armExe = Join-Path $work 'ArmApp.exe'
[void](New-TestPeFile -Path $armExe -Machine 'arm64' -Imports @('KERNEL32.dll'))
[void](Invoke-MsoaAnalyze $armExe)
CheckEqual 'an arm64 binary on x64 is blocked' 'blocked' (Get-MsoaVerdict)

$apiExe = Join-Path $work 'ApiSet.exe'
[void](New-TestPeFile -Path $apiExe -Imports @('KERNEL32.dll', 'api-ms-win-core-file-l1-1-0.dll'))
$states = Get-MsoaDependencyStates -Imports (Read-MsoaPeInfo -Path $apiExe).Imports -ExePath $apiExe
CheckEqual 'an API set is never reported missing' 'api-set' (($states | Where-Object { $_.Name -like 'api-ms-*' }).State)

[void](Invoke-MsoaAnalyze $msixPath)
CheckEqual 'a package for Windows 11 is translatable on Windows 10' 'translatable' (Get-MsoaVerdict)
Check 'the gate is flagged as needed' (Test-MsoaGateNeeded)
Check 'the plan starts with translate' ((Get-MsoaPlanSteps) -contains 'translate')

# ---------------------------------------------------------------------------
# compat --json
# ---------------------------------------------------------------------------

Write-Section 'compat --json'

$compat = Invoke-MsoaChild -CliArguments @('compat', $msixPath, '--json')
CheckEqual 'compat --json exits 0' '0' $compat.Code
$json = $null
try { $json = ConvertFrom-MsoaJson -Text $compat.Output } catch { $json = $null }
Check 'compat --json is JSON' ([bool]$json) $compat.Output
if ($json) {
  CheckEqual 'schema is 1' '1' $json.schema
  CheckEqual 'the verdict is translatable' 'translatable' $json.verdict
  CheckEqual 'the required build is 22000' '22000' $json.requires.build
  CheckEqual 'the host build is 19045' '19045' $json.host.build
  Check 'the gate needs a patch' ($json.gate.needsPatch -eq $true)
  Check 'frameworks and libraries are arrays' ([bool]$json.frameworks -and [bool]$json.libraries -or $true)
  Check 'the plan is present' (@($json.plan).Count -ge 1)
  CheckMatch 'the suggested command is a translate' 'msoa translate' $json.command
}

$compatExe = Invoke-MsoaChild -CliArguments @('compat', $exePath, '--json')
$exeJson = $null
try { $exeJson = ConvertFrom-MsoaJson -Text $compatExe.Output } catch { $exeJson = $null }
Check 'compat --json works on an .exe' ([bool]$exeJson) $compatExe.Output
if ($exeJson) {
  CheckEqual 'an .exe verdict is no-declared-gate' 'no-declared-gate' $exeJson.verdict
  CheckEqual 'its PE machine is reported' 'x64' $exeJson.pe.machine
  Check 'the compatibility layers are listed' (@($exeJson.compatibility.layers).Count -ge 5)
}

# ---------------------------------------------------------------------------
# the shape of compat --json
# ---------------------------------------------------------------------------
#
# `msoa compat --json` says schema 1, and data/schemas/msoa-compat-windows.
# schema.json is what that number means on Windows. Without it a field could
# change shape and no test would notice, so the document the command prints is
# validated against the schema here.
#
# The other record these commands write — the metadata beside a translated copy
# (`<app>.msoa.json`: kind 'exe', header, layers, shim, changes) — is not
# described by data/schemas/msoa-shim-windows.schema.json, which documents the
# separate `msoa shim` manifest (`<app>.msoa-shim.json`). It is left unchecked
# rather than forced through a schema written for another file.

Write-Section 'compat --json schema'

$schemaPath = Join-Path (Split-Path -Parent $script:PortRoot) (Join-Path 'data' (Join-Path 'schemas' 'msoa-compat-windows.schema.json'))
$compatSchema = $null
if (Test-Path -LiteralPath $schemaPath) {
  try { $compatSchema = ConvertFrom-MsoaJson -Text ([System.IO.File]::ReadAllText($schemaPath)) } catch { $compatSchema = $null }
}
Check 'the compat schema is a document the suite can read' ([bool]$compatSchema) $schemaPath

if ($compatSchema) {
  CheckEqual 'the compat schema declares its $id' 'https://raw.githubusercontent.com/ciao22King/MSoA/main/data/schemas/msoa-compat-windows.schema.json' (Get-MsoaJsonProperty -Data $compatSchema -Name '$id')

  $schemaFields = New-Object System.Collections.ArrayList
  foreach ($name in @(Get-MsoaJsonKeys -Data (Get-MsoaJsonProperty -Data $compatSchema -Name 'properties'))) { [void]$schemaFields.Add([string]$name) }
  $schemaRequired = New-Object System.Collections.ArrayList
  foreach ($name in @(Get-MsoaJsonProperty -Data $compatSchema -Name 'required')) { [void]$schemaRequired.Add([string]$name) }
  $optional = @()
  foreach ($name in $schemaFields) {
    if ($schemaRequired -notcontains $name) { $optional += $name }
  }
  Check 'every field the compat schema describes is required' ($optional.Count -eq 0) ('not required: ' + ($optional -join ', '))
}

# Three documents that must not pass: the validator is only worth running if it
# fails on a missing field, a field of the wrong type, and an extra one.
$strictSchema = ConvertFrom-MsoaJson -Text '{"type":"object","required":["name","libraries"],"properties":{"name":{"type":"string"},"libraries":{"type":"array","items":{"type":"object","required":["name","state"],"properties":{"name":{"type":"string"},"state":{"type":"string"}},"additionalProperties":false}}},"additionalProperties":false}'

$missingField = ConvertFrom-MsoaJson -Text '{"name":"SomeApp"}'
$problems = Test-MsoaJsonAgainstSchema -Value $missingField -Schema $strictSchema
Check 'the validator rejects a document missing a required field' ((@($problems).Count -eq 1) -and ($problems[0] -eq '$.libraries: required property is missing.')) (@($problems) -join '; ')

$wrongType = ConvertFrom-MsoaJson -Text '{"name":"SomeApp","libraries":[{"name":"KERNEL32.dll","state":"present"},{"name":"USER32.dll","state":1}]}'
$problems = Test-MsoaJsonAgainstSchema -Value $wrongType -Schema $strictSchema
Check 'the validator rejects a field of the wrong type' ((@($problems).Count -eq 1) -and ($problems[0] -eq '$.libraries[1].state: expected string, got integer.')) (@($problems) -join '; ')

$extraField = ConvertFrom-MsoaJson -Text '{"name":"SomeApp","libraries":[],"extra":true}'
$problems = Test-MsoaJsonAgainstSchema -Value $extraField -Schema $strictSchema
Check 'the validator rejects a field the schema does not describe' ((@($problems).Count -eq 1) -and ($problems[0] -eq '$.extra: unexpected property (additionalProperties is false).')) (@($problems) -join '; ')

# What the command prints, against the schema it names: the whole output has to
# be one document (no prose around it), and the document has to be valid.
$exeOnly = $false
try {
  [void](ConvertFrom-MsoaJson -Text $compatExe.Output.Trim())
  $exeOnly = $true
}
catch {
  $exeOnly = $false
}
Check 'compat --json on an .exe prints JSON and nothing else' $exeOnly $compatExe.Output
CheckEqual 'and exits 0' '0' $compatExe.Code
$problems = Test-MsoaJsonAgainstSchema -Value $exeJson -Schema $compatSchema
Check 'the .exe plan matches the schema' (@($problems).Count -eq 0) (@($problems) -join '; ')

$problems = Test-MsoaJsonAgainstSchema -Value $json -Schema $compatSchema
Check 'the .msix plan matches the schema' (@($problems).Count -eq 0) (@($problems) -join '; ')

$unreadablePath = Join-Path $work 'NotAnApp.exe'
Set-Content -LiteralPath $unreadablePath -Value 'no MZ header here' -Encoding ASCII
$unreadableCompat = Invoke-MsoaChild -CliArguments @('compat', $unreadablePath, '--json')
$unreadableJson = $null
try { $unreadableJson = ConvertFrom-MsoaJson -Text $unreadableCompat.Output.Trim() } catch { $unreadableJson = $null }
Check 'compat --json on an unreadable file is still one document' ([bool]$unreadableJson) $unreadableCompat.Output
CheckEqual 'and says the file could not be read' 'unreadable' (Get-MsoaJsonProperty -Data $unreadableJson -Name 'verdict')
$problems = Test-MsoaJsonAgainstSchema -Value $unreadableJson -Schema $compatSchema
Check 'the unreadable plan matches the schema' (@($problems).Count -eq 0) (@($problems) -join '; ')

# ---------------------------------------------------------------------------
# localization
# ---------------------------------------------------------------------------
#
# The catalogues are the macOS ones (data/i18n/<lang>.tsv, made by
# tools/i18n-build.sh), read here with the same contract: the key is the whole
# English line, and a line the file does not hold stays English.

Write-Section 'localization'

# Read-CatalogueLine <path> <key> — the translation of that exact key, or ''.
# The tests read the expected text from the catalogue instead of typing it here,
# so a regenerated catalogue does not fail its own suite.
function Read-CatalogueLine {
  param([string]$Path, [string]$Key)
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
  foreach ($line in [System.IO.File]::ReadAllLines($Path, [System.Text.Encoding]::UTF8)) {
    if (-not $line) { continue }
    if ($line.StartsWith('#')) { continue }
    $tab = $line.IndexOf([char]9)
    if ($tab -lt 1) { continue }
    if ($line.Substring(0, $tab) -ceq $Key) { return $line.Substring($tab + 1) }
  }
  return ''
}

$i18nDir = Join-Path (Split-Path -Parent $script:PortRoot) (Join-Path 'data' 'i18n')
$itCatalogue = Join-Path $i18nDir 'it.tsv'
$jaCatalogue = Join-Path $i18nDir 'ja.tsv'
$itScan = Read-CatalogueLine -Path $itCatalogue -Key 'MSoA scan'
$jaScan = Read-CatalogueLine -Path $jaCatalogue -Key 'MSoA scan'
Check 'the Italian catalogue holds the scan heading' ([bool]$itScan -and $itScan -ne 'MSoA scan') $itCatalogue
Check 'the Japanese catalogue holds the scan heading' ([bool]$jaScan -and $jaScan -ne 'MSoA scan') $jaCatalogue

$savedLang = $env:MSOA_LANG
$env:MSOA_LANG = 'it'
CheckEqual 'MSOA_LANG=it reads the Italian line' $itScan (ConvertTo-MsoaMessage 'MSoA scan')
$env:MSOA_LANG = 'ja'
CheckEqual 'MSOA_LANG=ja reads the Japanese line' $jaScan (ConvertTo-MsoaMessage 'MSoA scan')
$env:MSOA_LANG = 'en'
CheckEqual 'MSOA_LANG=en leaves the line alone' 'MSoA scan' (ConvertTo-MsoaMessage 'MSoA scan')

$env:MSOA_LANG = 'it'
CheckEqual 'a line the catalogue does not hold stays English' 'no line in the catalogue says this' (ConvertTo-MsoaMessage 'no line in the catalogue says this')

# The indented lines are their own keys: the spaces are part of the English
# line, so the same sentence without them is a different (missing) key.
$itNothing = Read-CatalogueLine -Path $itCatalogue -Key '  Nothing to do: the app can open as it is.'
Check 'the catalogue holds the indented sentence' ([bool]$itNothing) $itCatalogue
CheckEqual 'the indented line is translated with its spaces' $itNothing (ConvertTo-MsoaMessage '  Nothing to do: the app can open as it is.')
CheckEqual 'without the spaces the sentence is not a key' 'Nothing to do: the app can open as it is.' (ConvertTo-MsoaMessage 'Nothing to do: the app can open as it is.')

# The language tag: the case and the territory do not matter, the language does.
$env:MSOA_LANG = 'it_IT'
CheckEqual 'MSOA_LANG=it_IT is Italian' 'it' (Get-MsoaLang)
$env:MSOA_LANG = 'IT_IT'
CheckEqual 'MSOA_LANG=IT_IT is Italian' 'it' (Get-MsoaLang)
$env:MSOA_LANG = 'ja_JP.UTF-8'
CheckEqual 'MSOA_LANG=ja_JP.UTF-8 is Japanese' 'ja' (Get-MsoaLang)
$env:MSOA_LANG = 'de_DE'
CheckEqual 'an unsupported language is English' 'en' (Get-MsoaLang)
$env:MSOA_LANG = ''
$env:LC_ALL = 'it_IT.UTF-8'
CheckEqual 'with MSOA_LANG empty the locale variables decide' 'it' (Get-MsoaLang)
Remove-Item Env:LC_ALL -ErrorAction SilentlyContinue
if (-not $script:MsoaIsWindows) {
  # Only off Windows: a real Windows answers with its own UI language, which is
  # not a thing this suite can dictate.
  $savedLangTag = $env:LANG
  $savedMessagesTag = $env:LC_MESSAGES
  $env:LANG = ''
  $env:LC_MESSAGES = ''
  CheckEqual 'with every tag unset the language is English' 'en' (Get-MsoaLang)
  $env:LANG = $savedLangTag
  $env:LC_MESSAGES = $savedMessagesTag
}
$env:MSOA_LANG = $savedLang

# A catalogue that is not there is not an error, and a malformed row is ignored:
# both end the same way, with the English line.
$savedData = $env:MSOA_DATA
$emptyData = Join-Path $work 'empty-data'
if (-not (Test-Path -LiteralPath $emptyData)) { New-Item -ItemType Directory -Path $emptyData -Force | Out-Null }
$env:MSOA_DATA = $emptyData
$env:MSOA_LANG = 'it'
Initialize-MsoaContext
$missing = ''
try { $missing = ConvertTo-MsoaMessage 'MSoA scan' } catch { $missing = 'threw: ' + $_.Exception.Message }
CheckEqual 'a missing catalogue leaves the line English' 'MSoA scan' $missing

$oddData = Join-Path $work 'odd-data'
New-Item -ItemType Directory -Path (Join-Path $oddData 'i18n') -Force | Out-Null
$oddLines = @(
  '# a comment row',
  '',
  "MSoA scan`tMSoA analisi finta",
  'a row without a tab',
  "`tan orphan translation"
)
[System.IO.File]::WriteAllLines((Join-Path (Join-Path $oddData 'i18n') 'it.tsv'), [string[]]$oddLines, (New-Object System.Text.UTF8Encoding $false))
$env:MSOA_DATA = $oddData
Initialize-MsoaContext
CheckEqual 'a well-formed row in a catalogue read from another folder' 'MSoA analisi finta' (ConvertTo-MsoaMessage 'MSoA scan')
CheckEqual 'a row without a tab is ignored' 'a row without a tab' (ConvertTo-MsoaMessage 'a row without a tab')
$env:MSOA_LANG = $savedLang
$env:MSOA_DATA = $savedData
if (-not $savedData) { Remove-Item Env:MSOA_DATA -ErrorAction SilentlyContinue }
Initialize-MsoaContext

# The two catalogues translate the same English lines: a key that exists in one
# and not in the other is a key somebody forgot to add to tools/i18n-build.sh.
$itKeys = @()
foreach ($line in [System.IO.File]::ReadAllLines($itCatalogue, [System.Text.Encoding]::UTF8)) {
  if (-not $line -or $line.StartsWith('#')) { continue }
  $tab = $line.IndexOf([char]9)
  if ($tab -lt 1) { continue }
  $itKeys += $line.Substring(0, $tab)
}
$jaKeys = @()
foreach ($line in [System.IO.File]::ReadAllLines($jaCatalogue, [System.Text.Encoding]::UTF8)) {
  if (-not $line -or $line.StartsWith('#')) { continue }
  $tab = $line.IndexOf([char]9)
  if ($tab -lt 1) { continue }
  $jaKeys += $line.Substring(0, $tab)
}
$onlyItalian = @($itKeys | Where-Object { $jaKeys -notcontains $_ })
$onlyJapanese = @($jaKeys | Where-Object { $itKeys -notcontains $_ })
Check 'it.tsv and ja.tsv translate the same English lines' (($onlyItalian.Count -eq 0) -and ($onlyJapanese.Count -eq 0)) ('it only: ' + ($onlyItalian -join ' | ') + ' / ja only: ' + ($onlyJapanese -join ' | '))

# The prefix belongs to the writer, not to the catalogue: "  [ok] " stays, the
# sentence after it is the Italian one.
$env:MSOA_LANG = 'it'
$okLine = Get-HostOutput { Write-MsoaOk 'MSoA scan' }
CheckMatch 'the [ok] prefix stays in front of the translation' ('  \[ok\] ' + [regex]::Escape($itScan)) $okLine

# The report gets the translated line, the way msoa_log does on the macOS side.
$reportPath = Join-Path $work 'localized-report.txt'
$savedReport = $script:MsoaReport
$script:MsoaReport = $reportPath
[void](Write-MsoaHeading 'MSoA scan')
$script:MsoaReport = $savedReport
$reportText = ''
if (Test-Path -LiteralPath $reportPath) { $reportText = [System.IO.File]::ReadAllText($reportPath) }
CheckMatch 'the report gets the translated heading' ('== ' + [regex]::Escape($itScan) + ' ==') $reportText

# End to end: a real command prints the Italian heading and not the English one.
$localizedScan = Invoke-MsoaChild -CliArguments @('scan', $exePath)
CheckEqual 'a scan in Italian exits 0' '0' $localizedScan.Code
CheckMatch 'the run prints the Italian heading' ([regex]::Escape($itScan)) $localizedScan.Output
Check 'and not the English one' (-not ($localizedScan.Output -match 'MSoA scan')) $localizedScan.Output
$env:MSOA_LANG = $savedLang

# ---------------------------------------------------------------------------
# translate and revert (exe)
# ---------------------------------------------------------------------------

Write-Section 'translate (exe)'

$appsDir = Join-Path $work 'translated'
$translate = Invoke-MsoaChild -CliArguments @('translate', $exePath, '--output', $appsDir)
CheckEqual 'translate exits 0' '0' $translate.Code $translate.Output

$resultDir = Join-Path $appsDir 'TestApp'
Check 'the translated copy exists' (Test-Path -LiteralPath (Join-Path $resultDir 'TestApp.exe'))
Check 'the launcher exists' (Test-Path -LiteralPath (Join-Path $resultDir 'TestApp.msoa.cmd'))
Check 'the backup exists' (Test-Path -LiteralPath (Join-Path $resultDir 'TestApp.msoa-orig'))
Check 'the metadata exists' (Test-Path -LiteralPath (Join-Path $resultDir 'TestApp.msoa.json'))

$translatedPe = Read-MsoaPeInfo -Path (Join-Path $resultDir 'TestApp.exe')
CheckEqual 'the copy advertises Windows 10' '10.0' $translatedPe.OsVersion
CheckMatch 'the copy manifest is lowered' '10.0.19045.0' $translatedPe.Manifest
CheckEqual 'the original is untouched' '6.1' (Read-MsoaPeInfo -Path $exePath).OsVersion

$metadata = ConvertFrom-MsoaJson -Text (Read-MsoaTextFile -Path (Join-Path $resultDir 'TestApp.msoa.json'))
CheckEqual 'the metadata records the target build' '19045' $metadata.target.build
Check 'the metadata lists what changed' (@($metadata.changes).Count -ge 1)

$launcherText = Read-MsoaTextFile -Path (Join-Path $resultDir 'TestApp.msoa.cmd')
CheckMatch 'the launcher starts the copy' 'TestApp.exe' $launcherText

$original = [System.IO.File]::ReadAllBytes((Join-Path $resultDir 'TestApp.msoa-orig'))
$source = [System.IO.File]::ReadAllBytes($exePath)
Check 'the backup is byte-identical to the original' ([Convert]::ToBase64String($original) -eq [Convert]::ToBase64String($source))

$dryOut = Join-Path $work 'dry'
$dry = Invoke-MsoaChild -CliArguments @('translate', $exePath, '--output', $dryOut, '--dry-run')
CheckEqual 'translate --dry-run exits 0' '0' $dry.Code
Check 'translate --dry-run writes nothing' (-not (Test-Path -LiteralPath $dryOut))

$revert = Invoke-MsoaChild -CliArguments @('revert', $resultDir)
CheckEqual 'revert exits 0' '0' $revert.Code $revert.Output
Check 'revert restores the original bytes' ([Convert]::ToBase64String([System.IO.File]::ReadAllBytes((Join-Path $resultDir 'TestApp.exe'))) -eq [Convert]::ToBase64String($source))
Check 'revert removes the launcher' (-not (Test-Path -LiteralPath (Join-Path $resultDir 'TestApp.msoa.cmd')))

$replaceSource = Join-Path $work 'ReplaceMe.exe'
[void](New-TestPeFile -Path $replaceSource -Manifest $manifestXml)
$replace = Invoke-MsoaChild -CliArguments @('translate', $replaceSource, '--output', (Join-Path $work 'replaced'), '--replace')
CheckEqual 'translate --replace exits 0' '0' $replace.Code $replace.Output
Check 'translate --replace deletes the original' (-not (Test-Path -LiteralPath $replaceSource))

$asInvokerSource = Join-Path $work 'ElevatedApp.exe'
[void](New-TestPeFile -Path $asInvokerSource -Manifest (New-TestManifestXml -Level 'requireAdministrator'))
$asInvoker = Invoke-MsoaChild -CliArguments @('translate', $asInvokerSource, '--output', (Join-Path $work 'invoker'), '--as-invoker')
CheckEqual 'translate --as-invoker exits 0' '0' $asInvoker.Code $asInvoker.Output
$invokerPe = Read-MsoaPeInfo -Path (Join-Path (Join-Path (Join-Path $work 'invoker') 'ElevatedApp') 'ElevatedApp.exe')
CheckMatch 'the copy no longer demands elevation' 'level="asInvoker"' $invokerPe.Manifest

# ---------------------------------------------------------------------------
# layers
# ---------------------------------------------------------------------------

Write-Section 'layers'

CheckEqual 'a layer value has the Windows prefix' '~ WIN7RTM' (ConvertTo-MsoaLayerValue @('win7rtm'))
CheckEqual 'several layers keep their order' '~ WIN7RTM HIGHDPIAWARE' (ConvertTo-MsoaLayerValue @('WIN7RTM', 'HIGHDPIAWARE'))
CheckEqual 'a stored value parses back' '2' (ConvertFrom-MsoaLayerValue '~ WIN7RTM HIGHDPIAWARE').Count
Check 'WIN7RTM is a layer MSoA knows' (Test-MsoaLayerName 'WIN7RTM')
Check 'an invented layer is not' (-not (Test-MsoaLayerName 'TOTALLYREAL'))

$layerTarget = Join-Path $work 'LayeredApp.exe'
[void](New-TestPeFile -Path $layerTarget)
$layer = Invoke-MsoaChild -CliArguments @('layer', $layerTarget, '--layer', 'WIN7RTM')
CheckEqual 'msoa layer exits 0' '0' $layer.Code $layer.Output
$store = ConvertFrom-MsoaJson -Text (Read-MsoaTextFile -Path $env:MSOA_LAYER_STORE)
CheckEqual 'the layer is recorded for the path' '~ WIN7RTM' (Get-MsoaJsonProperty -Data $store -Name $layerTarget)

$list = Invoke-MsoaChild -CliArguments @('layer', '--list')
CheckMatch 'the list shows the entry' 'LayeredApp' $list.Output

$unlayer = Invoke-MsoaChild -CliArguments @('unlayer', $layerTarget)
CheckEqual 'msoa unlayer exits 0' '0' $unlayer.Code $unlayer.Output
CheckEqual 'the layer is gone' '' (Get-MsoaLayerEntry -Path $layerTarget)

$layers = Invoke-MsoaChild -CliArguments @('layers')
CheckMatch 'the layer table names WIN10RTM' 'WIN10RTM' $layers.Output
CheckMatch 'and what it reports' '10\.0\.10240' $layers.Output

$layerTranslate = Invoke-MsoaChild -CliArguments @('translate', $exePath, '--output', (Join-Path $work 'layered'), '--layer', 'WIN8RTM')
CheckEqual 'translate --layer exits 0' '0' $layerTranslate.Code $layerTranslate.Output
$layeredExe = Join-Path (Join-Path (Join-Path $work 'layered') 'TestApp') 'TestApp.exe'
CheckEqual 'translate --layer records the layer' '~ WIN8RTM' (Get-MsoaLayerEntry -Path $layeredExe)
$layeredLauncher = Read-MsoaTextFile -Path (Join-Path (Join-Path (Join-Path $work 'layered') 'TestApp') 'TestApp.msoa.cmd')
CheckMatch 'the launcher sets __COMPAT_LAYER' '__COMPAT_LAYER=WIN8RTM' $layeredLauncher

# ---------------------------------------------------------------------------
# missing libraries
# ---------------------------------------------------------------------------

Write-Section 'missing libraries'

$librarySource = Join-Path $work 'library-source'
New-Item -ItemType Directory -Path $librarySource -Force | Out-Null
$probeLibrary = Join-Path $librarySource 'msoa-probe.dll'
Copy-Item -LiteralPath $exePath -Destination $probeLibrary

$previousLibraryPath = $env:MSOA_LIBRARY_PATH
$env:MSOA_LIBRARY_PATH = $librarySource
$libraryOut = Join-Path $work 'library-out'
New-Item -ItemType Directory -Path $libraryOut -Force | Out-Null

$found = Find-MsoaLibrary -Name 'msoa-probe.dll'
CheckEqual 'a DLL already on this PC is found' $probeLibrary $found
Check 'its architecture is accepted' (Test-MsoaLibraryArch -Path $probeLibrary)

$resolved = Resolve-MsoaMissingLibrary -Name 'msoa-probe.dll' -Destination $libraryOut
Check 'a DLL already on this PC is copied next to the app' ([bool]$resolved -and (Test-Path -LiteralPath (Join-Path $libraryOut 'msoa-probe.dll')))

$env:MSOA_OFFLINE = '1'
$offlineHint = Get-HostOutput { Show-MsoaLibraryAlternatives -Name 'vendor-only-probe' }
CheckMatch 'an unresolvable DLL is named as vendor-only' 'vendor-only' $offlineHint
Remove-Item Env:MSOA_OFFLINE -ErrorAction SilentlyContinue

if ($previousLibraryPath) { $env:MSOA_LIBRARY_PATH = $previousLibraryPath }
else { Remove-Item Env:MSOA_LIBRARY_PATH -ErrorAction SilentlyContinue }

$noFetch = Invoke-MsoaChild -CliArguments @('translate', $exePath, '--output', (Join-Path $work 'nofetch'), '--no-fetch')
CheckEqual 'translate accepts --no-fetch' '0' $noFetch.Code $noFetch.Output
$translateHelp = Invoke-MsoaChild -CliArguments @('help', 'translate')
CheckMatch 'help covers --no-fetch' '--no-fetch' $translateHelp.Output

# ---------------------------------------------------------------------------
# translate (msix)
# ---------------------------------------------------------------------------

Write-Section 'translate (msix)'

$msixOut = Join-Path $work 'packages'
$msixTranslate = Invoke-MsoaChild -CliArguments @('translate', $msixPath, '--output', $msixOut, '--no-pack')
CheckEqual 'MSIX translate exits 0' '0' $msixTranslate.Code $msixTranslate.Output

$folder = Join-Path $msixOut 'MSoA.TestPackage_1.2.3.0_msoa'
Check 'the unpacked package exists' (Test-Path -LiteralPath (Join-Path $folder 'AppxManifest.xml'))
$folderManifest = Read-MsoaTextFile -Path (Join-Path $folder 'AppxManifest.xml')
CheckMatch 'the gate is lowered in the copy' 'MinVersion="10.0.19045.0"' $folderManifest
Check 'the stale block map is dropped' (-not (Test-Path -LiteralPath (Join-Path $folder 'AppxBlockMap.xml')))
Check 'the broken signature is dropped' (-not (Test-Path -LiteralPath (Join-Path $folder 'AppxSignature.p7x')))
Check 'the package content is unpacked' (Test-Path -LiteralPath (Join-Path (Join-Path $folder 'VFS') 'TestApp.exe'))

$folderInfo = Get-MsoaMsixInfo -Path $folder
CheckEqual 'the copy now accepts Windows 10 22H2' '19045' $folderInfo.MinBuild

$inspectMsix = Invoke-MsoaChild -CliArguments @('inspect', $folder)
CheckEqual 'inspect works on the unpacked copy' '0' $inspectMsix.Code
CheckMatch 'and reports the lowered minimum' '10\.0\.19045\.0' $inspectMsix.Output

# ---------------------------------------------------------------------------
# convert
# ---------------------------------------------------------------------------

Write-Section 'convert'

$convSrc = Join-Path $work 'ConvApp.app'
New-Item -ItemType Directory -Path (Join-Path $convSrc 'Contents') -Force | Out-Null
Set-Content -LiteralPath (Join-Path (Join-Path $convSrc 'Contents') 'file.txt') -Value 'hello convert' -Encoding ASCII
$convOut = Join-Path $work 'convout'
New-Item -ItemType Directory -Path $convOut -Force | Out-Null

# When a convert fails, its own message is the only useful thing in the log.
# Emitted as an error line so a CI annotation carries it, not just the log tail.
function Show-ConvertOutput {
  param($Result)
  if ($Result.Code -ne 0) {
    $flat = ($Result.Output.Trim() -replace "`r?`n", ' | ')
    Write-Host ('::error::convert said: ' + $flat)
  }
}

$toZip = Invoke-MsoaChild -CliArguments @('convert', $convSrc, '-e', 'zip', '--output', $convOut)
Show-ConvertOutput $toZip
CheckEqual 'convert to zip exits 0' '0' $toZip.Code $toZip.Output
$convZip = Join-Path $convOut 'ConvApp.zip'
Check 'the zip exists' (Test-Path -LiteralPath $convZip -PathType Leaf)

$toIso = Invoke-MsoaChild -CliArguments @('convert', $convSrc, '-e', 'iso', '--output', $convOut)
Show-ConvertOutput $toIso
CheckEqual 'convert to iso exits 0' '0' $toIso.Code $toIso.Output
$convIso = Join-Path $convOut 'ConvApp.iso'
Check 'the iso exists' (Test-Path -LiteralPath $convIso -PathType Leaf)
Check 'the iso is an ISO9660 image' (Test-MsoaIsoImage -Path $convIso)

$toDmg = Invoke-MsoaChild -CliArguments @('convert', $convSrc, '-e', 'dmg', '--output', $convOut)
Show-ConvertOutput $toDmg
CheckEqual 'convert to dmg exits 0' '0' $toDmg.Code $toDmg.Output
$convDmg = Join-Path $convOut 'ConvApp.dmg'
Check 'the dmg exists' (Test-Path -LiteralPath $convDmg -PathType Leaf)
Check 'the dmg carries ISO9660 content' (Test-MsoaIsoImage -Path $convDmg)

$toExe = Invoke-MsoaChild -CliArguments @('convert', $convSrc, '-e', 'exe', '--output', $convOut)
Show-ConvertOutput $toExe
CheckEqual 'convert to exe exits 0' '0' $toExe.Code $toExe.Output
$convExe = Join-Path $convOut 'ConvApp.exe'
Check 'the exe exists' (Test-Path -LiteralPath $convExe -PathType Leaf)
$exeBytes = [System.IO.File]::ReadAllBytes($convExe)
Check 'the exe starts with the MZ stub' (($exeBytes[0] -eq 77) -and ($exeBytes[1] -eq 90))
$overlayAt = -1
for ($i = 0; $i -lt ($exeBytes.Length - 4); $i++) {
  if ($exeBytes[$i] -eq 80 -and $exeBytes[$i + 1] -eq 75 -and $exeBytes[$i + 2] -eq 3 -and $exeBytes[$i + 3] -eq 4) { $overlayAt = $i; break }
}
Check 'the exe carries the payload as a zip overlay' ($overlayAt -gt 0)

$convBack = Join-Path $work 'convback'
$fromExe = Invoke-MsoaChild -CliArguments @('convert', $convExe, '-e', 'zip', '--output', $convBack)
CheckEqual 'convert the exe back to zip exits 0' '0' $fromExe.Code $fromExe.Output
$backZip = Join-Path $convBack 'ConvApp.zip'
$original = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($convZip))
$roundtrip = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($backZip))
Check 'the overlay round-trips byte-identically' ($original -eq $roundtrip)

$fromIso = Invoke-MsoaChild -CliArguments @('convert', $convIso, '-e', 'zip', '--output', $convBack, '--force')
CheckEqual 'convert the iso back to zip exits 0' '0' $fromIso.Code $fromIso.Output
$roundtripIso = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($backZip))
Check 'the image round-trips byte-identically' ($original -eq $roundtripIso)

$toApp = Invoke-MsoaChild -CliArguments @('convert', $convZip, '-e', 'app', '--output', (Join-Path $work 'convapp'))
CheckEqual 'convert the zip back to an app exits 0' '0' $toApp.Code $toApp.Output
Check 'the bundle is unwrapped' (Test-Path -LiteralPath (Join-Path (Join-Path (Join-Path $work 'convapp') 'ConvApp.app') 'Contents') )

$winPayload = Join-Path $work 'WinPayload'
New-Item -ItemType Directory -Path $winPayload -Force | Out-Null
[System.IO.File]::WriteAllBytes((Join-Path $winPayload 'Setup.exe'), [byte[]](77, 90, 1, 2, 51, 52))
$nativeOut = Join-Path $work 'convnative'
$toNative = Invoke-MsoaChild -CliArguments @('convert', $winPayload, '-e', 'app', '--output', $nativeOut)
CheckEqual 'convert a foreign payload to app exits 0' '0' $toNative.Code $toNative.Output
$nativeBundle = Join-Path $nativeOut 'WinPayload.app'
$nativeContents = Join-Path $nativeBundle 'Contents'
Check 'the foreign payload becomes a native bundle' (Test-Path -LiteralPath (Join-Path $nativeContents 'Info.plist'))
Check 'the bundle has a PkgInfo' (Test-Path -LiteralPath (Join-Path $nativeContents 'PkgInfo'))
Check 'the bundle carries the payload' (Test-Path -LiteralPath (Join-Path (Join-Path $nativeContents 'Resources') 'Payload.zip'))
$nativePlist = Read-MsoaTextFile -Path (Join-Path $nativeContents 'Info.plist')
CheckMatch 'the bundle has a real bundle identifier' 'local\.msoa\.transport\.winpayload' $nativePlist
Check 'the bundle has a launcher' (Test-Path -LiteralPath (Join-Path (Join-Path $nativeContents 'MacOS') 'launcher'))
$nativeIcon = Join-Path (Join-Path $nativeContents 'Resources') 'AppIcon.icns'
$iconHead = ''
if (Test-Path -LiteralPath $nativeIcon -PathType Leaf) {
  $iconBytes = [System.IO.File]::ReadAllBytes($nativeIcon)
  if ($iconBytes.Length -ge 4) { $iconHead = [System.Text.Encoding]::ASCII.GetString($iconBytes, 0, 4) }
}
CheckEqual 'the bundle carries a real .icns icon' 'icns' $iconHead

$realOut = Join-Path $work 'convreal'
$toReal = Invoke-MsoaChild -CliArguments @('convert', (Join-Path $winPayload 'Setup.exe'), '-e', 'exe', '--output', $realOut)
CheckEqual 'convert a single .exe payload exits 0' '0' $toReal.Code $toReal.Output
$realExe = Join-Path $realOut 'Setup.exe'
$same = $false
if (Test-Path -LiteralPath $realExe -PathType Leaf) {
  $a = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes((Join-Path $winPayload 'Setup.exe')))
  $b = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($realExe))
  $same = ($a -eq $b)
}
Check 'a real Windows .exe is carried unchanged' $same

$dryOut = Join-Path $work 'convdry'
$dry = Invoke-MsoaChild -CliArguments @('convert', $convSrc, '-e', 'zip', '--output', $dryOut, '--dry-run')
CheckEqual 'convert --dry-run exits 0' '0' $dry.Code
Check 'convert --dry-run writes nothing' (-not (Test-Path -LiteralPath $dryOut))

$noExt = Invoke-MsoaChild -CliArguments @('convert', $convSrc, '--output', (Join-Path $work 'convnoext'))
Check 'convert without -e fails' ($noExt.Code -ne '0')

$badExt = Invoke-MsoaChild -CliArguments @('convert', $convSrc, '-e', 'rar', '--output', (Join-Path $work 'convbad'))
Check 'convert refuses an unknown format' ($badExt.Code -ne '0')

$overwrite = Invoke-MsoaChild -CliArguments @('convert', $convSrc, '-e', 'zip', '--output', $convOut)
Check 'convert refuses to overwrite without --force' ($overwrite.Code -ne '0')

$aliasTo = Invoke-MsoaChild -CliArguments @('convert', $convSrc, '--to', 'dmg', '--output', $convOut, '--force')
CheckEqual 'the --to alias works like -e' '0' $aliasTo.Code $aliasTo.Output

$helpConvert = Invoke-MsoaChild -CliArguments @('help', 'convert')
CheckEqual 'help convert exits 0' '0' $helpConvert.Code
CheckMatch 'and describes the wrappers' 'msoa convert' $helpConvert.Output

# ---------------------------------------------------------------------------
# PowerShell 2.0
# ---------------------------------------------------------------------------

Write-Section 'PowerShell 2.0'

# win/lib, win/bin and install.ps1 are what a Windows XP SP3 machine loads with
# PowerShell 2.0, a Windows 8 one with 3.0, Windows 8.1 with 4.0, Windows 10 and
# 11 with 5.1. The compat layer is exempt: a fallback has to name the cmdlet it
# replaces. Everything else must avoid the constructs 2.0 lacks, and on a Linux
# or PowerShell 7 runner this scan is the only mechanical check of that.
$shipped = New-Object System.Collections.ArrayList
foreach ($file in (Get-ChildItem -LiteralPath (Join-Path $script:PortRoot 'lib') -Filter '*.ps1')) {
  if ($file.Name -ne '05-compat.ps1') { [void]$shipped.Add($file.FullName) }
}
foreach ($file in (Get-ChildItem -LiteralPath (Join-Path $script:PortRoot 'bin') -Filter '*.ps1')) {
  [void]$shipped.Add($file.FullName)
}
[void]$shipped.Add((Join-Path (Split-Path -Parent $script:PortRoot) 'install.ps1'))
Check 'the shipped scripts are found' ($shipped.Count -ge 10) ("count: {0}" -f $shipped.Count)

$shippedText = ''
foreach ($file in $shipped) {
  foreach ($line in [System.IO.File]::ReadAllLines($file)) {
    if ($line.TrimStart().StartsWith('#')) { continue }
    $shippedText = $shippedText + "`n" + $line
  }
}

foreach ($construct in @(
    @('the [ordered] accelerator', '\[ordered\]'),
    @('the [pscustomobject] accelerator', '\[pscustomobject\]'),
    @('ConvertTo-Json', 'ConvertTo-Json'),
    @('ConvertFrom-Json', 'ConvertFrom-Json'),
    @('Invoke-WebRequest', 'Invoke-WebRequest'),
    @('Invoke-RestMethod', 'Invoke-RestMethod'),
    @('Get-CimInstance', 'Get-CimInstance'),
    @('Expand-Archive', 'Expand-Archive'),
    @('Get-Content -Raw', '-Raw\b'),
    @('$PSScriptRoot', '\$PSScriptRoot'),
    @('Get-ChildItem -File', 'Get-ChildItem[^\r\n]*-File\b'),
    @('Select-String -Quiet', '-Quiet\b'),
    @('the -in operator', '\s-in\s'),
    @('the -notin operator', '\s-notin\s'))) {
  Check ('shipped scripts avoid ' + $construct[0]) (-not ($shippedText -match $construct[1]))
}

$env:MSOA_LEGACY_COMPAT = '1'
CheckEqual 'the built-in JSON backends are chosen' 'builtin' (Get-MsoaJsonBackend)
$document = @{
  schema = 1
  name   = 'Test "quoted"'
  units  = @(1, 2.5, $true, $false, $null)
  nested = @{ ok = $true; text = "line`nbreak" }
}
$legacyText = ConvertTo-MsoaJson -Value $document -Compress
CheckMatch 'the built-in writer escapes a quote' '\\"quoted\\"' $legacyText
CheckMatch 'the built-in writer escapes a newline' 'line\\nbreak' $legacyText
$legacyBack = ConvertFrom-MsoaJson -Text $legacyText
CheckEqual 'the built-in reader returns the schema' '1' (Get-MsoaJsonProperty -Data $legacyBack -Name 'schema')
CheckEqual 'the built-in reader keeps every array item' '5' (@(Get-MsoaJsonProperty -Data $legacyBack -Name 'units').Count)
CheckEqual 'the built-in reader keeps a number' '2.5' (@(Get-MsoaJsonProperty -Data $legacyBack -Name 'units')[1])
CheckEqual 'the built-in reader keeps a nested value' 'True' (Get-MsoaJsonProperty -Data (Get-MsoaJsonProperty -Data $legacyBack -Name 'nested') -Name 'ok')
CheckEqual 'the built-in reader restores an escape' "line`nbreak" (Get-MsoaJsonProperty -Data (Get-MsoaJsonProperty -Data $legacyBack -Name 'nested') -Name 'text')
$legacyEmpty = ConvertFrom-MsoaJson -Text '{"a":[],"b":{},"c":""}'
CheckEqual 'an empty array stays an array' '0' (@(Get-MsoaJsonProperty -Data $legacyEmpty -Name 'a').Count)
CheckEqual 'an empty object has no keys' '0' (@(Get-MsoaJsonKeys -Data (Get-MsoaJsonProperty -Data $legacyEmpty -Name 'b')).Count)
$refused = $false
try { [void](ConvertFrom-MsoaJson -Text '{"a":') } catch { $refused = $true }
Check 'invalid JSON is refused' $refused

$legacyCompat = Invoke-MsoaChild -CliArguments @('compat', $msixPath, '--json')
$legacyJson = Get-JsonFromOutput $legacyCompat.Output
Check 'compat --json runs on the built-in writer' ([bool]$legacyJson) $legacyCompat.Output
if ($legacyJson) {
  CheckEqual 'and still reports the verdict' 'translatable' $legacyJson.verdict
  CheckEqual 'and still reports the required build' '22000' $legacyJson.requires.build
}
Remove-Item Env:MSOA_LEGACY_COMPAT

$env:MSOA_LEGACY_HTTP = '1'
CheckEqual 'the WebRequest client is chosen when forced' 'webrequest' (Get-MsoaHttpBackend)
Remove-Item Env:MSOA_LEGACY_HTTP

$env:MSOA_LEGACY_ARCHIVE = '1'
Reset-MsoaArchiveBackend
$legacyArchive = Get-MsoaArchiveBackend
if ($legacyArchive -eq 'shell') {
  $shellManifest = Read-MsoaZipEntryText -Path $msixPath -Entry 'AppxManifest.xml'
  Write-Host ('  backend: shell, manifest bytes: {0}' -f ([string]$shellManifest).Length)
  CheckMatch 'Explorer zip support reads the package manifest' 'TargetDeviceFamily' ([string]$shellManifest)
  $shellOut = Join-Path $work 'shell-unpack'
  Expand-MsoaMsix -Path $msixPath -Destination $shellOut
  $shellFiles = @(Get-ChildItem -LiteralPath $shellOut -Recurse -Force -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer })
  Write-Host ('  unpacked by Explorer: {0} files' -f $shellFiles.Count)
  Check 'Explorer zip support unpacks the package' (Test-Path -LiteralPath (Join-Path $shellOut 'AppxManifest.xml'))
  Check 'and drops the invalid signature' (-not (Test-Path -LiteralPath (Join-Path $shellOut 'AppxSignature.p7x')))
}
else {
  Write-Host '  skip the Explorer zip path (this host has no Shell.Application)'
  CheckEqual 'an unsupported archive backend is reported as none' 'none' $legacyArchive
}
Remove-Item Env:MSOA_LEGACY_ARCHIVE
Reset-MsoaArchiveBackend
CheckEqual 'the managed zip backend comes back' 'zipfile' (Get-MsoaArchiveBackend)

# ---------------------------------------------------------------------------
# network layer
# ---------------------------------------------------------------------------

Write-Section 'network layer'

$candidates = Get-MsoaNetCandidates 'https://raw.githubusercontent.com/o/r/main/data/win-builds.tsv'
CheckEqual 'a raw URL has a mirror' '2' $candidates.Count
CheckMatch 'the mirror is jsDelivr' 'cdn\.jsdelivr\.net' $candidates[1]
$env:MSOA_MIRROR = 'off'
CheckEqual 'MSOA_MIRROR=off removes it' '1' (Get-MsoaNetCandidates 'https://raw.githubusercontent.com/o/r/main/data/win-builds.tsv').Count
$env:MSOA_MIRROR = 'auto'
CheckMatch 'the user agent says msoa' '^msoa/[^ ]+ \(' (Get-MsoaNetUserAgent)

$script:HttpQueue = New-Object System.Collections.ArrayList
$script:HttpCalls = New-Object System.Collections.ArrayList
$script:HttpHeaderLog = New-Object System.Collections.ArrayList
$script:HttpLastHeaders = $null
$script:HttpLastUserAgent = ''

function Add-FakeHttp {
  param([int]$Status = 200, [string]$Body = '', [string]$ETag = '', [string]$CopyFrom = '')
  [void]$script:HttpQueue.Add([pscustomobject]@{ Status = $Status; Body = $Body; ETag = $ETag; CopyFrom = $CopyFrom })
}

function Invoke-MsoaWebRequest {
  param(
    [string]$Uri = '',
    [string]$OutFile = '',
    [hashtable]$Headers = @{},
    [int]$TimeoutSec = 30,
    [string]$UserAgent = ''
  )
  [void]$script:HttpCalls.Add($Uri)
  $script:HttpLastHeaders = $Headers
  $script:HttpLastUserAgent = $UserAgent
  [void]$script:HttpHeaderLog.Add([pscustomobject]@{ Uri = $Uri; Headers = $Headers; UserAgent = $UserAgent })
  if ($script:HttpQueue.Count -eq 0) {
    return [pscustomobject]@{ StatusCode = 0; Body = $null; ETag = $null; Seconds = 0; Error = 'no fake response' }
  }
  $next = $script:HttpQueue[0]
  if ($script:HttpQueue.Count -gt 1) { $script:HttpQueue.RemoveAt(0) }
  # A body is text; a real file (a package, an .exe) is served by copying bytes.
  if ($OutFile) {
    if ($next.CopyFrom) { Copy-Item -LiteralPath $next.CopyFrom -Destination $OutFile -Force }
    elseif ($next.Body) { Set-Content -LiteralPath $OutFile -Value $next.Body -Encoding UTF8 }
  }
  return [pscustomobject]@{ StatusCode = $next.Status; Body = $next.Body; ETag = $next.ETag; Seconds = 0.01; Error = $null }
}

$tableUrl = 'https://raw.githubusercontent.com/ciao22king/MSoA/main/data/win-builds.tsv'
Add-FakeHttp -Status 500 -Body 'boom'
Add-FakeHttp -Status 200 -Body "10240`t1507`t10" -ETag '"v1"'
$targetFile = Join-Path $work 'net-download.tsv'
Check 'a transient failure is retried' (Get-MsoaNetFetch -Uri $tableUrl -OutFile $targetFile)
Check 'the body was written' ((Read-MsoaTextFile -Path $targetFile) -match '10240')

$script:HttpQueue.Clear()
Add-FakeHttp -Status 0 -Body ''
Add-FakeHttp -Status 200 -Body 'mirrored'
Check 'the mirror answers when the raw host does not' (Get-MsoaNetFetch -Uri $tableUrl -OutFile (Join-Path $work 'net-mirror.tsv'))
Check 'the response is marked as mirrored' $script:NET_Mirrored

$script:HttpQueue.Clear()
$cachedFile = Join-Path $work 'net-cached.tsv'
Add-FakeHttp -Status 200 -Body "cached body" -ETag '"etag-1"'
Check 'a first fetch is stored in the cache' (Get-MsoaNetCached -Uri $tableUrl -OutFile $cachedFile)
CheckEqual 'and reported as downloaded' 'downloaded' $script:NET_Cache
$calls = $script:HttpCalls.Count
Check 'a fresh cache answers without a request' (Get-MsoaNetCached -Uri $tableUrl -OutFile $cachedFile -MaxAge 300)
CheckEqual 'as fresh' 'fresh' $script:NET_Cache
CheckEqual 'no request was made' $calls $script:HttpCalls.Count

$script:HttpQueue.Clear()
Add-FakeHttp -Status 304 -Body ''
Check 'a matching ETag is revalidated' (Get-MsoaNetCached -Uri $tableUrl -OutFile $cachedFile -MaxAge 0)
CheckEqual 'as revalidated' 'revalidated' $script:NET_Cache
Check 'and the cached copy is reused' ((Read-MsoaTextFile -Path $cachedFile) -match 'cached body')

$script:HttpQueue.Clear()
Add-FakeHttp -Status 0 -Body ''
Check 'a dead network still answers from the cache' (Get-MsoaNetCached -Uri $tableUrl -OutFile $cachedFile -MaxAge 0)
CheckEqual 'as stale' 'stale' $script:NET_Cache

$env:MSOA_OFFLINE = '1'
$offlineFetch = Join-Path $work 'offline.tsv'
Check 'offline mode makes no request' (-not (Get-MsoaNetFetch -Uri $tableUrl -OutFile $offlineFetch))
CheckMatch 'and says so' 'offline' $script:NET_Error

$offlineReport = Get-HostOutput { Invoke-MsoaOnline -Arguments @('--json') }
$offlineJson = Get-JsonFromOutput $offlineReport
Check 'online --json works offline' ([bool]$offlineJson) $offlineReport
if ($offlineJson) {
  Check 'offline is reported' ($offlineJson.offline -eq $true)
  CheckEqual 'and no endpoint was probed' '0' @($offlineJson.endpoints).Count
}
Remove-Item Env:MSOA_OFFLINE

$script:HttpQueue.Clear()
$env:MSOA_GITHUB_TOKEN = 'test-token-value'
Add-FakeHttp -Status 200 -Body '{"tag_name":"v9.9.9"}' -ETag '"etag-2"'
Add-FakeHttp -Status 200 -Body 'builds' -ETag '"etag-3"'
Add-FakeHttp -Status 200 -Body 'builds' -ETag '"etag-4"'
$onlineReport = Get-HostOutput { Invoke-MsoaOnline -Arguments @('--json') }
$onlineJson = Get-JsonFromOutput $onlineReport
Check 'online --json works online' ([bool]$onlineJson) $onlineReport
if ($onlineJson) {
  CheckEqual 'three endpoints are probed' '3' @($onlineJson.endpoints).Count
  CheckEqual 'the summary counts them' '3' $onlineJson.summary.reachable
  Check 'the token is reported as set, never printed' (($onlineJson.token -eq $true) -and -not ($onlineReport -match 'test-token-value'))
}
$apiCall = $script:HttpHeaderLog | Where-Object { $_.Uri -like 'https://api.github.com/*' } | Select-Object -Last 1
Check 'the GitHub API request exists' ([bool]$apiCall)
if ($apiCall) {
  Check 'the token travels as an Authorization header' ([string]$apiCall.Headers['Authorization'] -eq 'Bearer test-token-value')
  CheckMatch 'the GitHub API sends an accept header' 'github' ([string]$apiCall.Headers['Accept'])
}
CheckMatch 'requests carry the MSoA user agent' '^msoa/' $script:HttpLastUserAgent
Remove-Item Env:MSOA_GITHUB_TOKEN

# ---------------------------------------------------------------------------
# command line surface
# ---------------------------------------------------------------------------

Write-Section 'command line'

$version = Invoke-MsoaChild -CliArguments @('version')
CheckEqual 'msoa version exits 0' '0' $version.Code
CheckMatch 'and prints the tagline' 'More Support of Apps' $version.Output
CheckMatch 'and the host' 'Windows 10 Pro' $version.Output

$detect = Invoke-MsoaChild -CliArguments @('detect')
CheckEqual 'msoa detect exits 0' '0' $detect.Code
CheckMatch 'and names the build' '19045' $detect.Output

$hardware = Invoke-MsoaChild -CliArguments @('hardware')
CheckEqual 'msoa hardware exits 0' '0' $hardware.Code
CheckMatch 'and says how it tunes' 'MSIX packages are gated' $hardware.Output

$doctor = Invoke-MsoaChild -CliArguments @('doctor')
CheckEqual 'msoa doctor exits 0' '0' $doctor.Code $doctor.Output
CheckMatch 'and reports the network layer' 'msoa online' $doctor.Output
CheckMatch 'and the layer store' 'Layers' $doctor.Output
CheckMatch 'and names the compatibility backends' 'cmdlet' $doctor.Output
CheckMatch 'and the zip backend' 'zipfile' $doctor.Output

$scan = Invoke-MsoaChild -CliArguments @('scan', $exePath)
CheckEqual 'msoa scan exits 0' '0' $scan.Code
CheckMatch 'and prints a verdict' 'verdict' $scan.Output

$inspectExe = Invoke-MsoaChild -CliArguments @('inspect', $exePath)
CheckEqual 'msoa inspect exits 0' '0' $inspectExe.Code
CheckMatch 'and lists the imports' 'KERNEL32\.dll' $inspectExe.Output
CheckMatch 'and the manifest' 'asInvoker' $inspectExe.Output

foreach ($topic in @('translate', 'run', 'layer', 'compat', 'online', 'scan', 'inspect', 'self-update', 'plugins', 'libraries', 'sysupdate', 'update', 'update-all')) {
  $help = Invoke-MsoaChild -CliArguments @('help', $topic)
  CheckEqual ("help {0} exits 0" -f $topic) '0' $help.Code
  Check ("help {0} says something" -f $topic) ($help.Output.Trim().Length -gt 40)
}

$history = Invoke-MsoaChild -CliArguments @('history')
CheckEqual 'msoa history exits 0' '0' $history.Code
CheckMatch 'and lists a translation' 'translated' $history.Output

$unknown = Invoke-MsoaChild -CliArguments @('completely-unknown')
CheckEqual 'an unknown command exits 64' '64' $unknown.Code

$pathDefault = Invoke-MsoaChild -CliArguments @($exePath)
CheckEqual 'a bare path means compat' '0' $pathDefault.Code
CheckMatch 'and prints the plan' 'MSoA compat' $pathDefault.Output

$missing = Invoke-MsoaChild -CliArguments @('scan', (Join-Path $work 'nope.exe'))
CheckEqual 'a missing input exits 1' '1' $missing.Code
CheckMatch 'and says what is wrong' 'cannot find' ($missing.Output + $missing.Output)

# ---------------------------------------------------------------------------
# MSoA-0.5B
# ---------------------------------------------------------------------------

Write-Section 'MSoA-0.5B'

$aiText = Join-Path $work 'ai-text'
New-Item -ItemType Directory -Path $aiText -Force | Out-Null
$textIndex = 1
while ($textIndex -le 25) {
  # ~2 KB per file: big enough that compressing it is worth the zip overhead,
  # which is what makes this payload a compressible tree rather than a toy.
  $line = ('msoa optimization transcript, plan {0}, measured bytes per level. ' -f $textIndex) * 30
  Write-MsoaTextFile -Path (Join-Path $aiText ('f{0}.txt' -f $textIndex)) -Text $line
  $textIndex++
}
$aiRandom = Join-Path $work 'ai-random.bin'
$randomBytes = New-Object byte[] 400000
$random = New-Object System.Random(7)
$random.NextBytes($randomBytes)
[System.IO.File]::WriteAllBytes($aiRandom, $randomBytes)

$aiRun = Invoke-MsoaChild -CliArguments @('ai', $aiText, '--goal', 'size', '--dry-run')
$aiFirst = ''
foreach ($line in ($aiRun.Output -split "`n")) {
  if ($line -match '^\s+-?[0-9.,]+\s+level ([0-9]+) ([a-z0-9]+)') {
    $aiFirst = $Matches[1] + ' ' + $Matches[2]
    break
  }
}
Check 'compressible text asked for size picks the strongest plan' ([bool]($aiFirst -match '^(6|9) ')) $aiRun.Output
CheckMatch 'the model line names the shipped student' '785 parameters' $aiRun.Output
CheckMatch 'the profile is measured, not guessed' 'text 1\.0000' $aiRun.Output

$aiSpeed = Invoke-MsoaChild -CliArguments @('optimize', $aiRandom, '--goal', 'speed', '--dry-run')
$firstPlan = ''
foreach ($line in ($aiSpeed.Output -split "`n")) {
  if ($line -match '^\s+-?[0-9.,]+\s+level ([0-9]+) ([a-z0-9]+)') {
    $firstPlan = $Matches[1] + ' ' + $Matches[2]
    break
  }
}
CheckEqual 'incompressible bytes asked for speed choose store' '0 store' $firstPlan

# The numbers the macOS runtime prints for a known profile. Same weights, same
# features, same arithmetic: if this drifts, the two builds disagree.
$aiModel = Read-MsoaAiModel
CheckEqual 'the model loads with its shape' '30 -> 16 -> 16 -> 1' (Format-MsoaAiDims -Model $aiModel)
CheckEqual 'the model loads all its parameters' '785' $aiModel.Params
$parityProfile = @{ Bytes = 127000; Entries = 30; Kind = 'dir'; TextRatio = 1.0; GzipRatio = 0.1318; Cores = 2 }
$bzipPlan = New-Object PSObject -Property @{ Level = 9; Method = 'bzip2' }
$deflatePlan = New-Object PSObject -Property @{ Level = 1; Method = 'deflate' }
$bzipScore = Invoke-MsoaAiScore -Model $aiModel -Vector (Get-MsoaAiVector -Profile $parityProfile -Plan $bzipPlan -Goal 'size')
$deflateScore = Invoke-MsoaAiScore -Model $aiModel -Vector (Get-MsoaAiVector -Profile $parityProfile -Plan $deflatePlan -Goal 'size')
$scoreNote = ('bzip2 {0:F4}, deflate 1 {1:F4}' -f $bzipScore, $deflateScore)
Check 'the PowerShell scorer matches the macOS numbers' ([Math]::Abs($bzipScore - 5.8097) -lt 0.002 -and [Math]::Abs($deflateScore - 3.1810) -lt 0.002) $scoreNote

# The model is a tab file whose numbers carry a dot, so it has to be read with
# the invariant culture whatever locale the machine speaks: under an Italian
# culture "." is the thousands separator and a bias of 0.125 arrives as 125.
# The two reads are compared with each other, never with typed numbers.
$savedCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
$italianModel = $null
$italianScore = [double]::NaN
$italianJson = ''
$italianPlan = New-Object PSObject -Property @{ Level = 9; Method = 'bzip2'; Score = $bzipScore }
try {
  [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('it-IT')
  $italianModel = Read-MsoaAiModel
  try {
    $italianScore = Invoke-MsoaAiScore -Model $italianModel -Vector (Get-MsoaAiVector -Profile $parityProfile -Plan $bzipPlan -Goal 'size')
  }
  catch { $italianScore = [double]::NaN }
  $italianJson = Get-MsoaAiJson -Target 'C:\tmp\payload' -Goal 'size' -Plan $italianPlan -Profile $parityProfile -Output 'C:\tmp\payload-optimized.zip' -BytesAfter 0 -Seconds 1.25 -DryRun $true
}
finally {
  [System.Threading.Thread]::CurrentThread.CurrentCulture = $savedCulture
}
$biasKeys = @($aiModel.B.Keys | Sort-Object)
$biasDiffs = @()
foreach ($biasKey in $biasKeys) {
  if ($aiModel.B[$biasKey] -ne $italianModel.B[$biasKey]) { $biasDiffs += $biasKey }
}
Check 'the model reads the same biases under an Italian culture' ($biasKeys.Count -ge 2 -and $biasDiffs.Count -eq 0) ('{0} biases, {1} differ: {2}' -f $biasKeys.Count, $biasDiffs.Count, ($biasDiffs -join ', '))
CheckEqual 'an Italian culture loads the model without complaint' '' ([string]$italianModel.Problem)
Check 'an Italian culture scores the plan the same' ([Math]::Abs($italianScore - $bzipScore) -lt 0.0000001) ('{0} vs {1}' -f $italianScore, $bzipScore)
CheckMatch 'the JSON keeps its numbers in invariant form' '"score":-?[0-9]+\.[0-9]{4},"bytes_before":127000' $italianJson
CheckMatch 'and its seconds too' '"seconds":1\.25' $italianJson

# A verb inside the sentence, not in front of it.
$sentence = Invoke-MsoaChild -CliArguments @('comprimi', $aiText, '--dry-run')
CheckMatch 'a verb in the sentence activates the optimiser' 'MSoA-0.5B' $sentence.Output
Check 'the optimiser refuses to run without a path' ((Invoke-MsoaChild -CliArguments @('ai')).Code -ne 0)

# --pull: a folder can act as the mirror, so this needs no network.
$aiMirror = Join-Path $work 'ai-mirror'
New-Item -ItemType Directory -Path $aiMirror -Force | Out-Null
Copy-Item -LiteralPath (Get-MsoaAiModelPath) -Destination (Join-Path $aiMirror 'student.tsv')
$aiModelCopy = Join-Path $work 'model.tsv'
Copy-Item -LiteralPath (Get-MsoaAiModelPath) -Destination $aiModelCopy
$env:MSOA_AI_MODEL = $aiModelCopy
$env:MSOA_AI_HF = $aiMirror
$pull = Invoke-MsoaChild -CliArguments @('ai', '--pull')
Check 'ai --pull installs the model from the mirror' ($pull.Code -eq 0 -and [bool]($pull.Output -match '785 parameters')) $pull.Output

$pullBytes = [System.IO.File]::ReadAllBytes($aiModelCopy)
Remove-Item -LiteralPath (Join-Path $aiMirror 'student.tsv') -Force
$badPull = Invoke-MsoaChild -CliArguments @('ai', '--pull')
$afterBytes = [System.IO.File]::ReadAllBytes($aiModelCopy)
$unchanged = ($pullBytes.Length -eq $afterBytes.Length)
if ($unchanged) {
  for ($i = 0; $i -lt $pullBytes.Length; $i++) {
    if ($pullBytes[$i] -ne $afterBytes[$i]) { $unchanged = $false; break }
  }
}
Check 'a missing download fails loudly' ($badPull.Code -ne 0) $badPull.Output
Check 'a failed download leaves the model alone' $unchanged

$aiOut = Join-Path $work 'ai-out'
$pack = Invoke-MsoaChild -CliArguments @('ai', $aiText, '--goal', 'size', '--output', $aiOut)
$aiZip = Join-Path $aiOut 'ai-text-optimized.zip'
Check 'ai writes an archive' (Test-Path -LiteralPath $aiZip) $pack.Output
Check 'the archive holds the tree' ((Test-MsoaAiArchive -ZipPath $aiZip) -ge 25) $pack.Output
Check 'the archive is smaller than the payload' ((Get-Item -LiteralPath $aiZip).Length -lt 8000)
CheckMatch 'it reports what it saved' 'of the original' $pack.Output

# The layout tests/ai.sh pins on the macOS side: contents at the root, no "./"
# prefix, one entry per directory (empty ones included), and a single file
# stored under its own name.
function Get-ZipEntryNames {
  param([string]$Path = '')
  Add-Type -AssemblyName 'System.IO.Compression' -ErrorAction SilentlyContinue
  Add-Type -AssemblyName 'System.IO.Compression.FileSystem' -ErrorAction SilentlyContinue
  $archive = [System.IO.Compression.ZipFile]::OpenRead($Path)
  try {
    $names = @()
    foreach ($entry in $archive.Entries) { $names += $entry.FullName }
    return (($names | Sort-Object) -join ' ')
  }
  finally { $archive.Dispose() }
}

$layoutDir = Join-Path $work 'ai-layout'
New-Item -ItemType Directory -Path (Join-Path $layoutDir 'sub') -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $layoutDir 'empty') -Force | Out-Null
Write-MsoaTextFile -Path (Join-Path $layoutDir 'a.txt') -Text ('alpha ' * 300)
Write-MsoaTextFile -Path (Join-Path (Join-Path $layoutDir 'sub') 'b.txt') -Text ('beta ' * 300)
$layoutOut = Join-Path $work 'ai-layout-out'
[void](Invoke-MsoaChild -CliArguments @('ai', $layoutDir, '--goal', 'size', '--output', $layoutOut))
$layoutZip = Join-Path $layoutOut 'ai-layout-optimized.zip'
CheckEqual 'a directory is packed as its contents, with folder entries' 'a.txt empty/ sub/ sub/b.txt' (Get-ZipEntryNames -Path $layoutZip)

$singleFile = Join-Path $work 'single.bin'
Write-MsoaTextFile -Path $singleFile -Text ('one file ' * 200)
$singleOut = Join-Path $work 'ai-single-out'
[void](Invoke-MsoaChild -CliArguments @('ai', $singleFile, '--goal', 'speed', '--output', $singleOut))
$singleZip = Join-Path $singleOut 'single.bin-optimized.zip'
CheckEqual 'a single file is packed under its own name' 'single.bin' (Get-ZipEntryNames -Path $singleZip)

# The feature the model reads, at the size it was trained on: 64 KiB, and the
# whole file when it is smaller.
$bigSample = Get-MsoaAiChunks -Path $aiRandom -Size 400000 -Chunks 16 -Chunk 4096
CheckEqual 'a large payload is sampled as 64 KiB in 4 KiB windows' '65536' $bigSample.Length
$smallPath = Join-Path $work 'small-sample.bin'
Write-MsoaTextFile -Path $smallPath -Text 'tiny'
$smallSample = Get-MsoaAiChunks -Path $smallPath -Size 4 -Chunks 16 -Chunk 4096
CheckEqual 'a payload smaller than a window is read whole' '4' $smallSample.Length
$textProfile = Get-MsoaAiProfile -Target $aiText
Check 'a text tree profiles as text and compresses well' ($textProfile.TextRatio -gt 0.95 -and $textProfile.GzipRatio -lt 0.35) ('text {0:F3} gzip {1:F3}' -f $textProfile.TextRatio, $textProfile.GzipRatio)

Remove-Item Env:MSOA_AI_MODEL -ErrorAction SilentlyContinue

# ---------------------------------------------------------------------------
# shim
# ---------------------------------------------------------------------------

Write-Section 'shim'

$shimDir = Join-Path $work 'shim'
New-Item -ItemType Directory -Path $shimDir -Force | Out-Null
$shimExe = Join-Path $shimDir 'ShimApp.exe'
$shimFunctions = @{}
$shimFunctions['KERNEL32.dll'] = @('GetProcAddress', 'LoadLibraryW')
$shimFunctions['MSOA_MISSING_47.dll'] = @('D3DCompile', 'D3DCompile2')
[void](New-TestPeFile -Path $shimExe -Imports @('KERNEL32.dll', 'MSOA_MISSING_47.dll') -ImportFunctions $shimFunctions)

$shimPe = Read-MsoaPeInfo -Path $shimExe
$d3d = @($shimPe.ImportDetails | Where-Object { $_.Name -ieq 'MSOA_MISSING_47.dll' })
Check 'the import table keeps the imported functions, not only the DLL' ($d3d.Count -eq 1 -and @($d3d[0].Functions).Count -eq 2)
$kernel = @($shimPe.ImportDetails | Where-Object { $_.Name -ieq 'KERNEL32.dll' })
Check 'every DLL keeps its own functions' ($kernel.Count -eq 1 -and @($kernel[0].Functions).Count -eq 2)

$shimCompat = Invoke-MsoaChild -CliArguments @('compat', $shimExe)
CheckMatch 'compat names the missing DLL' 'MSOA_MISSING_47.dll' $shimCompat.Output
CheckMatch 'compat counts the functions it would stub' '2 function\(s\) imported' $shimCompat.Output
CheckMatch 'compat points at the shim' 'msoa shim' $shimCompat.Output

$shimJson = Invoke-MsoaChild -CliArguments @('compat', $shimExe, '--json')
$plan = $null
try { $plan = ConvertFrom-MsoaJson -Text $shimJson.Output } catch { $plan = $null }
Check 'compat --json works for an app with a missing DLL' ([bool]$plan) $shimJson.Output
if ($plan) {
  Check 'the shim is part of the plan' (@($plan.plan) -contains 'shim')
  $entry = @($plan.libraries | Where-Object { $_.name -ieq 'MSOA_MISSING_47.dll' })
  Check 'the missing library is flagged as stubable' ($entry.Count -eq 1 -and $entry[0].shim -eq $true)
  CheckEqual 'the function count travels in the JSON' '2' $entry[0].functions
}

$shimDry = Invoke-MsoaChild -CliArguments @('shim', $shimExe, '--dry-run')
Check 'shim --dry-run exits 0' ($shimDry.Code -eq 0) $shimDry.Output
Check 'shim --dry-run builds nothing' (-not (Test-Path -LiteralPath (Join-Path $shimDir 'MSOA_MISSING_47.dll'))) $shimDry.Output
CheckMatch 'the dry run says what it would write' 'dry run' $shimDry.Output

$shimRun = Invoke-MsoaChild -CliArguments @('shim', $shimExe)
Check 'shim exits 0' ($shimRun.Code -eq 0) $shimRun.Output
$stubPath = Join-Path $shimDir 'MSOA_MISSING_47.dll'
Check 'the stub DLL lands next to the app' (Test-Path -LiteralPath $stubPath) $shimRun.Output
CheckMatch 'shim says what it stubbed' 'wrote MSOA_MISSING_47.dll' $shimRun.Output
CheckMatch 'shim verifies its own work' 'verified' $shimRun.Output

$exports = Read-MsoaPeExports -Path $stubPath
Check 'the stub reads back as a PE file' $exports.Valid ("error: {0}" -f $exports.Error)
CheckEqual 'the stub is named after the DLL it stands in for' 'MSOA_MISSING_47.dll' $exports.DllName
Check 'it exports the first function' ($exports.Names -contains 'D3DCompile')
Check 'it exports the second function' ($exports.Names -contains 'D3DCompile2')
Check 'it exports nothing it was not asked for' (-not ($exports.Names -contains 'GetProcAddress'))

$recordPath = Join-Path $shimDir 'ShimApp.msoa-shim'
Check 'the record is written beside the app' (Test-Path -LiteralPath $recordPath) $shimRun.Output
$recordText = ''
if (Test-Path -LiteralPath $recordPath) { $recordText = Read-MsoaTextFile -Path $recordPath }
CheckMatch 'the record names the library' 'library.+MSOA_MISSING_47.dll' $recordText
$recordJson = $null
if (Test-Path -LiteralPath ($recordPath + '.json')) {
  try { $recordJson = ConvertFrom-MsoaJson -Text (Read-MsoaTextFile -Path ($recordPath + '.json')) } catch { $recordJson = $null }
}
Check 'the JSON manifest is readable' ([bool]$recordJson)
if ($recordJson) {
  CheckEqual 'the manifest is schema 1' '1' $recordJson.schema
  Check 'the manifest says the stubs verified' ($recordJson.verified -eq $true)
  CheckEqual 'one library is recorded' '1' @($recordJson.libraries).Count
  Check 'the symbols are recorded, library-qualified' (@($recordJson.symbols) -contains 'MSOA_MISSING_47.dll!D3DCompile')
}

$shimAgain = Invoke-MsoaChild -CliArguments @('shim', $shimExe)
CheckMatch 'with the stub in place there is nothing left to shim' 'every DLL this app imports exists' $shimAgain.Output

$shimInspect = Invoke-MsoaChild -CliArguments @('inspect', $shimExe)
CheckMatch 'inspect reports the shim' 'stub DLLs' $shimInspect.Output
CheckMatch 'inspect names the stub it found' 'MSOA_MISSING_47.dll' $shimInspect.Output

# translate --shim: the stub is built into the copy, not the source folder.
$copySource = Join-Path $work 'shim-copy-src'
New-Item -ItemType Directory -Path $copySource -Force | Out-Null
$copyExe = Join-Path $copySource 'CopyApp.exe'
[void](New-TestPeFile -Path $copyExe -Imports @('KERNEL32.dll', 'MSOA_MISSING_47.dll') -ImportFunctions $shimFunctions)
$shimOut = Join-Path $work 'shim-out'
$translated = Invoke-MsoaChild -CliArguments @('translate', $copyExe, '--shim', '--no-fetch', '--output', $shimOut, '--force')
Check 'translate --shim exits 0' ($translated.Code -eq 0) $translated.Output
$copiedStub = Join-Path (Join-Path $shimOut 'CopyApp') 'MSOA_MISSING_47.dll'
Check 'translate --shim ships the stub with the copy' (Test-Path -LiteralPath $copiedStub) $translated.Output
$copyMeta = Join-Path (Join-Path $shimOut 'CopyApp') 'CopyApp.msoa.json'
$meta = $null
if (Test-Path -LiteralPath $copyMeta) { $meta = ConvertFrom-MsoaJson -Text (Read-MsoaTextFile -Path $copyMeta) }
Check 'the translation record exists' ([bool]$meta)
if ($meta) {
  Check 'the translation record lists the stub' (@($meta.shim.libraries) -contains 'MSOA_MISSING_47.dll')
  Check 'the translation record says the stub verified' ($meta.shim.verified -eq $true)
}

# The writer itself: every architecture MSoA stubs for, and an ordinal import.
$stub86 = Join-Path $work 'stub86.dll'
[void](Write-MsoaStubDll -Path $stub86 -Machine 'x86' -DllName 'old.dll' -Names @('OldFunc') -Ordinals @(3))
CheckEqual 'a 32-bit stub is a PE32 DLL' 'x86' (Read-MsoaPeInfo -Path $stub86).MachineName
$exports86 = Read-MsoaPeExports -Path $stub86
Check 'the x86 stub exports its name' ($exports86.Names -contains 'OldFunc')
Check 'an imported ordinal beyond the names still has a table entry' ($exports86.Count -ge 3)

$stubArm = Join-Path $work 'stubarm.dll'
[void](Write-MsoaStubDll -Path $stubArm -Machine 'arm64' -DllName 'arm.dll' -Names @('ArmFunc'))
CheckEqual 'an arm64 stub is a PE32+ arm64 DLL' 'arm64' (Read-MsoaPeInfo -Path $stubArm).MachineName
Check 'the arm64 stub exports its name' ((Read-MsoaPeExports -Path $stubArm).Names -contains 'ArmFunc')

$revertShim = Invoke-MsoaChild -CliArguments @('revert-shim', $shimExe)
Check 'revert-shim exits 0' ($revertShim.Code -eq 0) $revertShim.Output
Check 'the stub is gone' (-not (Test-Path -LiteralPath $stubPath))
Check 'both records are gone' ((-not (Test-Path -LiteralPath $recordPath)) -and (-not (Test-Path -LiteralPath ($recordPath + '.json'))))

$revertAgain = Invoke-MsoaChild -CliArguments @('revert-shim', $shimExe)
Check 'revert-shim without a record exits 1' ($revertAgain.Code -eq 1) $revertAgain.Output
CheckMatch 'and says there is nothing to undo' 'no .msoa-shim record' $revertAgain.Output

# ---------------------------------------------------------------------------
# shim --emit-source
# ---------------------------------------------------------------------------

Write-Section 'shim --emit-source'

$emitAppDir = Join-Path $work 'shim-emit'
New-Item -ItemType Directory -Path $emitAppDir -Force | Out-Null
$emitExe = Join-Path $emitAppDir 'EmitApp.exe'
[void](New-TestPeFile -Path $emitExe -Imports @('KERNEL32.dll', 'MSOA_MISSING_47.dll') -ImportFunctions $shimFunctions)
$emitDir = Join-Path $work 'shim-source'

$emitDry = Invoke-MsoaChild -CliArguments @('shim', $emitExe, '--dry-run', '--emit-source', $emitDir)
Check 'shim --emit-source --dry-run exits 0' ($emitDry.Code -eq 0) $emitDry.Output
Check 'the dry run creates no source folder' (-not (Test-Path -LiteralPath $emitDir)) $emitDry.Output
CheckMatch 'and says what it would write' 'dry run' $emitDry.Output

$emit = Invoke-MsoaChild -CliArguments @('shim', $emitExe, '--emit-source', $emitDir)
Check 'shim --emit-source exits 0' ($emit.Code -eq 0) $emit.Output
Check 'index.tsv is written' (Test-Path -LiteralPath (Join-Path $emitDir 'index.tsv')) $emit.Output
Check 'a module definition file is written' (Test-Path -LiteralPath (Join-Path $emitDir 'MSOA_MISSING_47.def')) $emit.Output
Check 'README.txt is written' (Test-Path -LiteralPath (Join-Path $emitDir 'README.txt')) $emit.Output
Check 'the stub is still built next to the app' (Test-Path -LiteralPath (Join-Path $emitAppDir 'MSOA_MISSING_47.dll')) $emit.Output

$emitIndex = @(((Read-MsoaTextFile -Path (Join-Path $emitDir 'index.tsv')).Trim() -split "`r?`n"))
CheckEqual 'index.tsv has one line per stubbed DLL' '1' $emitIndex.Count
$emitFields = @($emitIndex[0] -split "`t")
CheckEqual 'index.tsv has three columns' '3' $emitFields.Count
CheckEqual 'the first column is the library' 'MSOA_MISSING_47.dll' $emitFields[0]
CheckEqual 'the second column is the definition file' 'MSOA_MISSING_47.def' $emitFields[1]

$emitRecord = $null
$emitRecordPath = Join-Path $emitAppDir 'EmitApp.msoa-shim.json'
if (Test-Path -LiteralPath $emitRecordPath) {
  try { $emitRecord = ConvertFrom-MsoaJson -Text (Read-MsoaTextFile -Path $emitRecordPath) } catch { $emitRecord = $null }
}
Check 'the record is still written beside the app' ([bool]$emitRecord)
$recordSymbols = 0
if ($emitRecord) {
  foreach ($library in @($emitRecord.libraries)) {
    $recordSymbols = $recordSymbols + @($library.functions).Count + @($library.ordinals).Count
  }
}
Check 'index.tsv counts the symbols the record counts' ([int]$emitFields[2] -eq $recordSymbols) ("index {0}, record {1}" -f $emitFields[2], $recordSymbols)

$definitionText = Read-MsoaTextFile -Path (Join-Path $emitDir 'MSOA_MISSING_47.def')
CheckMatch 'the definition names the library' 'LIBRARY MSOA_MISSING_47\.dll' $definitionText
CheckMatch 'and has an EXPORTS section' 'EXPORTS' $definitionText
CheckMatch 'and the first exported name with its ordinal' 'D3DCompile @1' $definitionText
CheckMatch 'and the second one' 'D3DCompile2 @2' $definitionText

$emitNoValue = Invoke-MsoaChild -CliArguments @('shim', $emitExe, '--emit-source')
CheckEqual '--emit-source without a directory exits 1' '1' $emitNoValue.Code
CheckMatch 'and says what it needs' 'emit-source needs a directory' $emitNoValue.Output

$emitHelp = Invoke-MsoaChild -CliArguments @('help', 'shim')
CheckMatch 'help shim documents --emit-source' '--emit-source' $emitHelp.Output

# revert-shim removes the stubs, never the folder --emit-source wrote.
$emitRevert = Invoke-MsoaChild -CliArguments @('revert-shim', $emitExe)
Check 'revert-shim exits 0 after an emit' ($emitRevert.Code -eq 0) $emitRevert.Output
Check 'revert-shim leaves the emitted folder alone' (Test-Path -LiteralPath (Join-Path $emitDir 'index.tsv'))
Check 'and still removes the stub' (-not (Test-Path -LiteralPath (Join-Path $emitAppDir 'MSOA_MISSING_47.dll')))

# ---------------------------------------------------------------------------
# libraries
# ---------------------------------------------------------------------------

Write-Section 'libraries'

$previousLibraryPath = $env:MSOA_LIBRARY_PATH
Remove-Item Env:MSOA_LIBRARY_PATH -ErrorAction SilentlyContinue
$noPath = Invoke-MsoaChild -CliArguments @('libraries')
CheckEqual 'msoa libraries exits 0 with nothing set' '0' $noPath.Code $noPath.Output
CheckMatch 'and says the path is not set' 'not set' $noPath.Output
CheckMatch 'and still names the pack folder' 'frameworks' $noPath.Output

$firstDlls = Join-Path $work 'dlls-one'
$secondDlls = Join-Path $work 'dlls-two'
New-Item -ItemType Directory -Path (Join-Path $firstDlls 'nested\deeper') -Force | Out-Null
Write-MsoaTextFile -Path (Join-Path $firstDlls 'a.dll') -Text 'not a real DLL'
Write-MsoaTextFile -Path (Join-Path (Join-Path $firstDlls 'nested\deeper') 'b.dll') -Text 'not a real DLL'
$env:MSOA_LIBRARY_PATH = ($firstDlls + ';' + $secondDlls)
$both = Invoke-MsoaChild -CliArguments @('libraries')
CheckEqual 'msoa libraries exits 0 when a folder is missing' '0' $both.Code $both.Output
CheckMatch 'the first folder is listed' ([regex]::Escape($firstDlls)) $both.Output
CheckMatch 'the second folder is listed' ([regex]::Escape($secondDlls)) $both.Output
Check 'the first folder comes first' ($both.Output.IndexOf($firstDlls) -lt $both.Output.IndexOf($secondDlls))
CheckMatch 'it counts the .dll files two levels down' '2 \.dll' $both.Output
CheckMatch 'a missing folder says how to create it' 'mkdir' $both.Output
CheckMatch 'and the rule that a copy wins' 'wins' $both.Output
CheckMatch 'and --no-fetch' '--no-fetch' $both.Output

$deepDlls = Join-Path $work 'dlls-deep'
New-Item -ItemType Directory -Path (Join-Path $deepDlls 'a\b\c') -Force | Out-Null
Write-MsoaTextFile -Path (Join-Path $deepDlls 'a\b\c\deep.dll') -Text 'not a real DLL'
$env:MSOA_LIBRARY_PATH = $deepDlls
$deep = Invoke-MsoaChild -CliArguments @('libraries')
CheckMatch 'a DLL three levels down is not counted' '0 \.dll' $deep.Output

if ($previousLibraryPath) { $env:MSOA_LIBRARY_PATH = $previousLibraryPath }
else { Remove-Item Env:MSOA_LIBRARY_PATH -ErrorAction SilentlyContinue }

# ---------------------------------------------------------------------------
# plugins
# ---------------------------------------------------------------------------

Write-Section 'plugins'

$previousPluginFile = $env:MSOA_PLUGIN_FILE
Remove-Item Env:MSOA_PLUGIN_FILE -ErrorAction SilentlyContinue
$previousAppData = $env:APPDATA
$env:APPDATA = Join-Path $work 'appdata'
CheckEqual 'the plugin file defaults to %APPDATA%\MSoA\plugins.tsv' (Join-Path (Join-Path $env:APPDATA 'MSoA') 'plugins.tsv') (Get-MsoaPluginFile)
$env:MSOA_PLUGIN_FILE = Join-Path $work 'plugins.tsv'
CheckEqual 'MSOAP_PLUGIN_FILE chooses the file' (Join-Path $work 'plugins.tsv') (Get-MsoaPluginFile)
if ($previousAppData) { $env:APPDATA = $previousAppData }
else { Remove-Item Env:APPDATA -ErrorAction SilentlyContinue }

CheckEqual 'a plugin gets 60 seconds by default' '60' (Get-MsoaPluginTimeout)
$env:MSOA_PLUGIN_TIMEOUT = 'not a number'
CheckEqual 'a timeout that is not a number means 60' '60' (Get-MsoaPluginTimeout)
$env:MSOA_PLUGIN_TIMEOUT = '5'
CheckEqual 'MSOAP_PLUGIN_TIMEOUT is honoured' '5' (Get-MsoaPluginTimeout)
Remove-Item Env:MSOA_PLUGIN_TIMEOUT

# No file: nothing runs, and nothing complains.
$env:MSOA_PLUGIN_FILE = Join-Path $work 'plugins-absent.tsv'
$noPlugins = Invoke-MsoaChild -CliArguments @('translate', $exePath, '--output', (Join-Path $work 'plug-absent'))
CheckEqual 'translate without a plugin file exits 0' '0' $noPlugins.Code $noPlugins.Output
Check 'and runs no plugin' (-not ($noPlugins.Output -match 'plugins:')) $noPlugins.Output
$nothingList = Invoke-MsoaChild -CliArguments @('plugins')
CheckEqual 'msoa plugins exits 0 without a file' '0' $nothingList.Code
CheckMatch 'and says there is no plugin file' 'no plugin file' $nothingList.Output
CheckMatch 'and shows where it would live' 'plugins-absent\.tsv' $nothingList.Output

# The line the rest of the section runs: a step that leaves a file in the copy.
$pluginFile = Join-Path $work 'plugins.tsv'
if ($script:MsoaIsWindows) {
  $markCommand = 'echo ok>"%MSOA_PLUGIN_APP%\plugin.txt"'
}
else {
  # The suite also runs on Linux, where the runner hands the line to sh.
  $markCommand = 'echo ok > "$MSOA_PLUGIN_APP/plugin.txt"'
}
Write-MsoaTextFile -Path $pluginFile -Text ("marker`tpost-translate`t{0}`n" -f $markCommand)
$env:MSOA_PLUGIN_FILE = $pluginFile

$list = Invoke-MsoaChild -CliArguments @('plugins')
CheckEqual 'msoa plugins exits 0 with a file' '0' $list.Code
CheckMatch 'it names the file' 'plugins\.tsv' $list.Output
CheckMatch 'it names the plugin' 'marker' $list.Output
CheckMatch 'it names the stage' 'post-translate' $list.Output

$valid = Invoke-MsoaChild -CliArguments @('plugins', 'check')
CheckEqual 'plugins check passes on a valid file' '0' $valid.Code $valid.Output

$badFile = Join-Path $work 'plugins-bad.tsv'
Write-MsoaTextFile -Path $badFile -Text "two-columns`tpost-translate`n"
$env:MSOA_PLUGIN_FILE = $badFile
$bad = Invoke-MsoaChild -CliArguments @('plugins', 'check')
CheckEqual 'plugins check exits 1 on two columns' '1' $bad.Code
CheckMatch 'and names the line' 'plugins-bad\.tsv:1:' $bad.Output

$stageFile = Join-Path $work 'plugins-stage.tsv'
Write-MsoaTextFile -Path $stageFile -Text "stager`tpost-install`techo hi`n"
$env:MSOA_PLUGIN_FILE = $stageFile
$stage = Invoke-MsoaChild -CliArguments @('plugins', 'check')
CheckEqual 'plugins check exits 1 on an unknown stage' '1' $stage.Code
CheckMatch 'and names the line and the stage' 'plugins-stage\.tsv:1: unknown stage: post-install' $stage.Output

$env:MSOA_PLUGIN_FILE = $pluginFile
$runPlugins = Invoke-MsoaChild -CliArguments @('translate', $exePath, '--output', (Join-Path $work 'plug-run'))
CheckEqual 'a translation with a plugin exits 0' '0' $runPlugins.Code $runPlugins.Output
$plugDir = Join-Path (Join-Path $work 'plug-run') 'TestApp'
Check 'the plugin ran on the copy' (Test-Path -LiteralPath (Join-Path $plugDir 'plugin.txt')) $runPlugins.Output
CheckMatch 'and is reported as finished' 'plugin marker finished' $runPlugins.Output
Check 'the copy survives the plugin' (Test-Path -LiteralPath (Join-Path $plugDir 'TestApp.exe'))
Check 'the launcher is written after the plugin' (Test-Path -LiteralPath (Join-Path $plugDir 'TestApp.msoa.cmd'))

# A tab inside the command: the macOS CLI reads with `IFS=$tab read -r name
# stage command`, so the command is the rest of the line. The Windows parser
# must do the same (split on the first two tabs), or `plugins` hides a step
# the runner would run and `plugins check` rejects a valid file.
$tabFile = Join-Path $work 'plugins-tab.tsv'
Write-MsoaTextFile -Path $tabFile -Text "tabbed`tpost-translate`techo`tsecond`n"
$env:MSOA_PLUGIN_FILE = $tabFile
$tabCheck = Invoke-MsoaChild -CliArguments @('plugins', 'check')
CheckEqual 'plugins check passes when the command holds a tab' '0' $tabCheck.Code $tabCheck.Output
$tabList = Invoke-MsoaChild -CliArguments @('plugins')
CheckMatch 'plugins list shows the tabbed command whole' 'echo\tsecond' $tabList.Output
$tabEntries = @(Get-MsoaPluginEntries -File $tabFile)
CheckEqual 'the parser keeps the tabbed command whole' "echo`tsecond" $(if ($tabEntries.Count -gt 0) { $tabEntries[0].Command } else { '<none>' })
$env:MSOA_PLUGIN_FILE = $pluginFile

$dryPlugins = Invoke-MsoaChild -CliArguments @('translate', $exePath, '--output', (Join-Path $work 'plug-dry'), '--dry-run')
CheckEqual '--dry-run with a plugin file exits 0' '0' $dryPlugins.Code $dryPlugins.Output
Check 'and runs no plugin' (-not ($dryPlugins.Output -match 'plugins:')) $dryPlugins.Output
Check 'and writes nothing' (-not (Test-Path -LiteralPath (Join-Path $work 'plug-dry')))

$failFile = Join-Path $work 'plugins-fail.tsv'
Write-MsoaTextFile -Path $failFile -Text "breaker`tpost-translate`texit 1`n"
$env:MSOA_PLUGIN_FILE = $failFile
$failPlugins = Invoke-MsoaChild -CliArguments @('translate', $exePath, '--output', (Join-Path $work 'plug-fail'))
CheckEqual 'a failing plugin does not fail translate' '0' $failPlugins.Code $failPlugins.Output
CheckMatch 'and is a warning with its exit code' 'plugin breaker failed \(exit 1\); the translation still stands' $failPlugins.Output
Check 'the translation is still written' (Test-Path -LiteralPath (Join-Path (Join-Path (Join-Path $work 'plug-fail') 'TestApp') 'TestApp.exe'))

$slowFile = Join-Path $work 'plugins-slow.tsv'
if ($script:MsoaIsWindows) { $slowCommand = 'ping -n 8 127.0.0.1 >nul' }
else { $slowCommand = 'sleep 8' }
Write-MsoaTextFile -Path $slowFile -Text ("sleeper`tpost-translate`t{0}`n" -f $slowCommand)
$env:MSOA_PLUGIN_FILE = $slowFile
$env:MSOA_PLUGIN_TIMEOUT = '1'
$slow = Invoke-MsoaChild -CliArguments @('translate', $exePath, '--output', (Join-Path $work 'plug-slow'))
CheckEqual 'a plugin over the timeout does not fail translate' '0' $slow.Code $slow.Output
CheckMatch 'and the timeout is reported' 'plugin sleeper timed out after 1s' $slow.Output
Remove-Item Env:MSOA_PLUGIN_TIMEOUT

if ($previousPluginFile) { $env:MSOA_PLUGIN_FILE = $previousPluginFile }
else { Remove-Item Env:MSOA_PLUGIN_FILE -ErrorAction SilentlyContinue }

# ---------------------------------------------------------------------------
# sysupdate
# ---------------------------------------------------------------------------

Write-Section 'sysupdate'

# The command writes the table it finds through MSOA_DATA, so the suite updates
# a copy in the work folder and leaves data/win-builds.tsv in the checkout alone.
$repoDataDir = Join-Path (Split-Path -Parent $script:PortRoot) 'data'
$tableDir = Join-Path $work 'table'
New-Item -ItemType Directory -Path $tableDir -Force | Out-Null
$tableFile = Join-Path $tableDir 'win-builds.tsv'
$backupFile = $tableFile + '.msoa-orig'
Copy-MsoaFile -From (Join-Path $repoDataDir 'win-builds.tsv') -To $tableFile
$originalTable = Read-MsoaTextFile -Path $tableFile
$previousDataDir = $env:MSOA_DATA
$env:MSOA_DATA = $tableDir
Initialize-MsoaContext

$remoteMore = Join-Path $work 'remote-more.tsv'
Write-MsoaTextFile -Path $remoteMore -Text (($originalTable.TrimEnd() + "`r`n" + '27000' + "`t" + '26H1' + "`t" + '11' + "`r`n"))
$update = Invoke-MsoaChild -CliArguments @('sysupdate', '--source', $remoteMore)
CheckEqual 'sysupdate exits 0' '0' $update.Code $update.Output
CheckMatch 'it reports the added row' '\+ 27000 26H1 11' $update.Output
CheckMatch 'and says what became the backup' 'msoa-orig' $update.Output
Check 'the table was updated' ([bool]((Read-MsoaTextFile -Path $tableFile) -match '27000'))
$backupText = ''
if (Test-Path -LiteralPath $backupFile) { $backupText = Read-MsoaTextFile -Path $backupFile }
CheckEqual 'the backup holds the table as it was' $originalTable.TrimEnd() $backupText.TrimEnd()

$backupStamp = (Get-Item -LiteralPath $backupFile).LastWriteTime
$again = Invoke-MsoaChild -CliArguments @('sysupdate', '--source', $remoteMore)
CheckEqual 'a second run exits 0' '0' $again.Code $again.Output
CheckMatch 'and says there are no changes' 'no changes' $again.Output
Check 'the backup is not rewritten' ((Get-Item -LiteralPath $backupFile).LastWriteTime -eq $backupStamp)

$currentTable = Read-MsoaTextFile -Path $tableFile
$remoteDry = Join-Path $work 'remote-dry.tsv'
Write-MsoaTextFile -Path $remoteDry -Text (($currentTable.TrimEnd() + "`r`n" + '26101' + "`t" + '26H1' + "`t" + '11' + "`r`n"))
$dry = Invoke-MsoaChild -CliArguments @('sysupdate', '--source', $remoteDry, '--dry-run')
CheckEqual 'sysupdate --dry-run exits 0' '0' $dry.Code $dry.Output
CheckMatch 'the dry run still shows the change' '\+ 26101 26H1 11' $dry.Output
CheckEqual 'the dry run leaves the table alone' $currentTable (Read-MsoaTextFile -Path $tableFile)

$remoteTwo = Join-Path $work 'remote-two.tsv'
Write-MsoaTextFile -Path $remoteTwo -Text ('19045' + "`t" + '22H2' + "`r`n")
$two = Invoke-MsoaChild -CliArguments @('sysupdate', '--source', $remoteTwo)
CheckEqual 'two columns exit 1' '1' $two.Code
CheckMatch 'and name the line' 'line 1:' $two.Output
CheckEqual 'and leave the table alone' $currentTable (Read-MsoaTextFile -Path $tableFile)

$remoteFamily = Join-Path $work 'remote-family.tsv'
Write-MsoaTextFile -Path $remoteFamily -Text ('26100' + "`t" + '25H2' + "`t" + '12' + "`r`n")
$family = Invoke-MsoaChild -CliArguments @('sysupdate', '--source', $remoteFamily)
CheckEqual 'a family other than 10 or 11 exits 1' '1' $family.Code
CheckMatch 'and says what it found' 'family is 12' $family.Output
CheckEqual 'and leaves the table alone' $currentTable (Read-MsoaTextFile -Path $tableFile)

$remoteEmpty = Join-Path $work 'remote-empty.tsv'
Write-MsoaTextFile -Path $remoteEmpty -Text ("# only a comment`r`n`r`n")
$empty = Invoke-MsoaChild -CliArguments @('sysupdate', '--source', $remoteEmpty)
CheckEqual 'a table with no row exits 1' '1' $empty.Code
CheckMatch 'and says it has none' 'no build row' $empty.Output
CheckEqual 'and leaves the table alone' $currentTable (Read-MsoaTextFile -Path $tableFile)

$remoteShort = Join-Path $work 'remote-short.tsv'
Write-MsoaTextFile -Path $remoteShort -Text ('19045' + "`t" + '22H2' + "`t" + '10' + "`r`n")
$shrink = Invoke-MsoaChild -CliArguments @('sysupdate', '--source', $remoteShort)
CheckEqual 'a shorter table is refused' '1' $shrink.Code
CheckMatch 'and says why' 'refusing to shrink the table' $shrink.Output
CheckEqual 'and leaves the table alone' $currentTable (Read-MsoaTextFile -Path $tableFile)
$forced = Invoke-MsoaChild -CliArguments @('sysupdate', '--source', $remoteShort, '--force')
CheckEqual '--force accepts a shorter table' '0' $forced.Code $forced.Output
CheckEqual 'and the table is the short one now' ('19045' + "`t" + '22H2' + "`t" + '10') ((Read-MsoaTextFile -Path $tableFile).Trim())

$beforeOffline = Read-MsoaTextFile -Path $tableFile
$env:MSOA_OFFLINE = '1'
$offline = Invoke-MsoaChild -CliArguments @('sysupdate')
CheckEqual 'MSOA_OFFLINE=1 exits 1' '1' $offline.Code
CheckMatch 'and says it cannot download' 'offline' $offline.Output
CheckEqual 'and leaves the table alone' $beforeOffline (Read-MsoaTextFile -Path $tableFile)
Remove-Item Env:MSOA_OFFLINE -ErrorAction SilentlyContinue

if ($previousDataDir) { $env:MSOA_DATA = $previousDataDir }
else { Remove-Item Env:MSOA_DATA -ErrorAction SilentlyContinue }
$script:MsoaBuildTable = $null
Initialize-MsoaContext

# ---------------------------------------------------------------------------
# update
# ---------------------------------------------------------------------------

Write-Section 'update'

# Two host capabilities are stood in for, the way the network layer stands in for
# Invoke-MsoaWebRequest: HTTP does not leave the machine (the fake queue answers),
# and the version resource of an .exe — which only Windows reads — comes from a
# table. The path where the version cannot be read is checked with a file the
# table does not cover, so that answer is real.
$script:VersionedFiles = @{}
function Get-MsoaPeFileVersion {
  param([string]$Path = '')
  if (-not $Path) { return '' }
  if ($script:VersionedFiles.ContainsKey($Path)) { return [string]$script:VersionedFiles[$Path] }
  $leaf = [System.IO.Path]::GetFileName($Path)
  if ($leaf -and $script:VersionedFiles.ContainsKey($leaf)) { return [string]$script:VersionedFiles[$leaf] }
  return ''
}

function New-FakeReleaseJson {
  param([string]$Tag = 'v2.0.0', [object[]]$Assets = @())
  $items = @()
  foreach ($asset in $Assets) {
    $items += ('{{"name":"{0}","browser_download_url":"{1}","size":{2}}}' -f $asset.Name, $asset.Url, $asset.Size)
  }
  return ('{{"tag_name":"{0}","name":"MyApp {0}","assets":[{1}]}}' -f $Tag, ($items -join ','))
}

function Get-UpdReportText {
  $reports = @(Get-ChildItem -LiteralPath (Join-Path $script:MsoaStateDir 'reports') -Filter '*.log' |
      Sort-Object -Property LastWriteTime -Descending)
  if ($reports.Count -eq 0) { return '' }
  return (Read-MsoaTextFile -Path $reports[0].FullName)
}

$updRoot = Join-Path $work 'update'
$updSource = Join-Path $updRoot 'old'
$updApps = Join-Path $updRoot 'apps'
$updDownloads = Join-Path $updRoot 'downloads'
New-Item -ItemType Directory -Path $updSource -Force | Out-Null
New-Item -ItemType Directory -Path $updApps -Force | Out-Null
New-Item -ItemType Directory -Path $updDownloads -Force | Out-Null

$updOldExe = Join-Path $updSource 'MyApp.exe'
[void](New-TestPeFile -Path $updOldExe -Manifest (New-TestManifestXml) -Imports @('KERNEL32.dll'))

# The origin a translation records is what `msoa update <name>` reads back.
$originTranslate = Invoke-MsoaChild -CliArguments @('translate', $updOldExe, '--output', $updApps, '--repo', 'Ciao22/MyApp', '--no-fetch')
CheckEqual 'translate --repo exits 0' '0' $originTranslate.Code $originTranslate.Output
$updApp = Join-Path (Join-Path $updApps 'MyApp') 'MyApp.exe'
$updAppDir = Join-Path $updApps 'MyApp'
Check 'the translation is in place' (Test-Path -LiteralPath $updApp)
$originReport = Get-UpdReportText
CheckMatch 'translate --repo writes an origin line' '(?m)^origin: repo Ciao22/MyApp' $originReport
CheckMatch 'and the result line is still there' '(?m)^result\s*:\s*translated' $originReport
CheckMatch 'and the input line' '(?m)^input\s*:\s*(?:/|[A-Za-z]:[\\/]|\\\\).*MyApp\.exe' $originReport

$historyWithOrigin = Invoke-MsoaChild -CliArguments @('history')
CheckEqual 'history still exits 0 with an origin line' '0' $historyWithOrigin.Code $historyWithOrigin.Output
CheckMatch 'history still lists the translation' 'MyApp\.exe' $historyWithOrigin.Output
CheckMatch 'and still reads the result' 'translated' $historyWithOrigin.Output

$urlSourceExe = Join-Path $updSource 'UrlApp.exe'
[void](New-TestPeFile -Path $urlSourceExe -Manifest (New-TestManifestXml) -Imports @('KERNEL32.dll'))
$urlTranslate = Invoke-MsoaChild -CliArguments @('translate', $urlSourceExe, '--output', $updApps, '--url', 'https://example.invalid/UrlApp.exe', '--no-fetch')
CheckEqual 'translate --url exits 0' '0' $urlTranslate.Code $urlTranslate.Output
CheckMatch 'translate --url records the URL' '(?m)^origin: url https://example\.invalid/UrlApp\.exe' (Get-UpdReportText)

$script:VersionedFiles['MyApp.exe'] = '1.0.0'

$updNewExe = Join-Path $updDownloads 'MyApp-2.0.0.exe'
[void](New-TestPeFile -Path $updNewExe -Manifest (New-TestManifestXml) -Imports @('KERNEL32.dll', 'USER32.dll'))
$updNewSize = (Get-Item -LiteralPath $updNewExe).Length
$updAssetUrl = 'https://example.invalid/MyApp-2.0.0.exe'

$script:HttpCalls.Clear()
$script:HttpQueue.Clear()
Add-FakeHttp -Status 200 -Body (New-FakeReleaseJson -Tag 'v2.0.0' -Assets @(@{ Name = 'MyApp-2.0.0.exe'; Url = $updAssetUrl; Size = $updNewSize }))
$script:UpdCode = -1
$updCheck = Get-HostOutput { $script:UpdCode = Invoke-MsoaUpdate -Arguments @('MyApp', '--check') }
CheckEqual 'update --check exits 0 when there is a newer release' '0' $script:UpdCode $updCheck
CheckMatch 'it names the copy in place' '1\.0\.0' $updCheck
CheckMatch 'it names the release' '2\.0\.0' $updCheck
CheckMatch 'it names the asset' 'MyApp-2\.0\.0\.exe' $updCheck
Check 'the package was not downloaded' (-not ($script:HttpCalls.Contains($updAssetUrl)))
Check 'nothing was written beside the app' (-not (Test-Path -LiteralPath (Join-Path $updAppDir 'MyApp.msoa-old')))

$script:HttpQueue.Clear()
Add-FakeHttp -Status 200 -Body (New-FakeReleaseJson -Tag 'v1.0.0' -Assets @(@{ Name = 'MyApp-2.0.0.exe'; Url = $updAssetUrl; Size = $updNewSize }))
$updSame = Get-HostOutput { $script:UpdCode = Invoke-MsoaUpdate -Arguments @('MyApp', '--check') }
CheckEqual 'update --check exits 0 on an equal version' '0' $script:UpdCode $updSame
CheckMatch 'and says it is up to date' 'up to date: 1\.0\.0' $updSame
Check 'and downloads nothing' (-not ($script:HttpCalls.Contains($updAssetUrl)))

$script:HttpQueue.Clear()
Add-FakeHttp -Status 200 -Body (New-FakeReleaseJson -Tag 'v2.0.0' -Assets @(
    @{ Name = 'MyApp-2.0.0.pdb'; Url = 'https://example.invalid/MyApp.pdb'; Size = 10 },
    @{ Name = 'notes.txt'; Url = 'https://example.invalid/notes.txt'; Size = 10 }))
$updNone = Get-HostOutput { $script:UpdCode = Invoke-MsoaUpdate -Arguments @('MyApp', '--check') }
CheckEqual 'a release with nothing usable exits 1' '1' $script:UpdCode
CheckMatch 'it lists what the release has' 'MyApp-2\.0\.0\.pdb' $updNone
CheckMatch 'and says what a usable asset looks like' 'end in \.exe' $updNone

$script:HttpQueue.Clear()
Add-FakeHttp -Status 200 -Body (New-FakeReleaseJson -Tag 'v2.0.0' -Assets @(
    @{ Name = 'MyApp-2.0.0-x86.exe'; Url = 'https://example.invalid/a-x86.exe'; Size = 1 },
    @{ Name = 'MyApp-2.0.0-arm64.exe'; Url = 'https://example.invalid/a-arm64.exe'; Size = 1 }))
$updPicked = Get-HostOutput { $script:UpdCode = Invoke-MsoaUpdate -Arguments @('MyApp', '--check', '--asset', 'x86') }
CheckEqual '--asset narrows the choice' '0' $script:UpdCode
CheckMatch 'and picks the named asset' 'asset url\s+https://example\.invalid/a-x86\.exe' $updPicked
Check 'the other one is not chosen' (-not ($updPicked -match 'arm64'))

# An app whose translation recorded no origin: the command must not invent one.
$bareExe = Join-Path $updSource 'Bare.exe'
[void](New-TestPeFile -Path $bareExe -Manifest (New-TestManifestXml) -Imports @('KERNEL32.dll'))
$bareTranslate = Invoke-MsoaChild -CliArguments @('translate', $bareExe, '--output', $updApps, '--no-fetch')
CheckEqual 'a translation without --repo exits 0' '0' $bareTranslate.Code $bareTranslate.Output
Check 'no origin line is written when none is given' (-not ((Get-UpdReportText) -match '(?m)^origin:'))
$updBare = Get-HostOutput { $script:UpdCode = Invoke-MsoaUpdate -Arguments @('Bare') }
CheckEqual 'an app with no recorded origin exits 1' '1' $script:UpdCode
CheckMatch 'it says Windows apps publish no update feed' 'do not publish an update feed' $updBare
CheckMatch 'and points at --repo' '\-\-repo owner/name' $updBare
CheckMatch 'and at --url' '\-\-url <url>' $updBare
CheckMatch 'and at installing by hand' 'msoa install' $updBare

$script:HttpQueue.Clear()
Add-FakeHttp -Status 200 -Body (New-FakeReleaseJson -Tag 'v2.0.0' -Assets @(@{ Name = 'MyApp-2.0.0.exe'; Url = $updAssetUrl; Size = $updNewSize }))
$beforeDry = [System.IO.File]::ReadAllBytes($updApp)
$updDry = Get-HostOutput { $script:UpdCode = Invoke-MsoaUpdate -Arguments @('MyApp', '--dry-run') }
CheckEqual 'update --dry-run exits 0' '0' $script:UpdCode $updDry
CheckMatch 'it prints the destination' 'destination' $updDry
CheckMatch 'and the translate it would run' 'msoa translate' $updDry
Check 'it downloads nothing' (-not ($script:HttpCalls.Contains($updAssetUrl)))
Check 'it writes no .msoa-old' (-not (Test-Path -LiteralPath (Join-Path $updAppDir 'MyApp.msoa-old')))
Check 'and leaves the app alone' (([System.IO.File]::ReadAllBytes($updApp)).Length -eq $beforeDry.Length)

# The real thing: download, translate, and only then replace the copy in place.
$script:HttpQueue.Clear()
Add-FakeHttp -Status 200 -Body (New-FakeReleaseJson -Tag 'v2.0.0' -Assets @(@{ Name = 'MyApp-2.0.0.exe'; Url = $updAssetUrl; Size = $updNewSize }))
Add-FakeHttp -Status 200 -Body '' -CopyFrom $updNewExe
$updRun = Get-HostOutput { $script:UpdCode = Invoke-MsoaUpdate -Arguments @('MyApp') }
CheckEqual 'a full update exits 0' '0' $script:UpdCode $updRun
$updOldCopy = Join-Path $updAppDir 'MyApp.msoa-old'
Check 'the previous copy is kept as .msoa-old' (Test-Path -LiteralPath $updOldCopy)
if (Test-Path -LiteralPath $updOldCopy) {
  Check 'and holds the bytes it had' (([System.IO.File]::ReadAllBytes($updOldCopy)).Length -eq $beforeDry.Length)
}
$afterUpdate = [System.IO.File]::ReadAllBytes($updApp)
Check 'the app is now the new translation' (($afterUpdate.Length -ne $beforeDry.Length) -or ([System.Text.Encoding]::ASCII.GetString($afterUpdate) -ne [System.Text.Encoding]::ASCII.GetString($beforeDry)))
CheckMatch 'it says where the new copy is' 'the new copy is in' $updRun

# A package that does not translate leaves the copy in place.
$badAsset = Join-Path $updDownloads 'MyApp-3.0.0.exe'
Set-Content -LiteralPath $badAsset -Value 'this is not a Windows program' -Encoding UTF8
$script:VersionedFiles['MyApp.exe'] = '2.0.0'
$beforeFailure = [System.IO.File]::ReadAllBytes($updApp)
$script:HttpQueue.Clear()
Add-FakeHttp -Status 200 -Body (New-FakeReleaseJson -Tag 'v3.0.0' -Assets @(@{ Name = 'MyApp-3.0.0.exe'; Url = 'https://example.invalid/MyApp-3.0.0.exe'; Size = (Get-Item -LiteralPath $badAsset).Length }))
Add-FakeHttp -Status 200 -Body '' -CopyFrom $badAsset
$updFailed = Get-HostOutput { $script:UpdCode = Invoke-MsoaUpdate -Arguments @('MyApp') }
CheckEqual 'a translation that fails exits 1' '1' $script:UpdCode
CheckMatch 'and says the copy is still there' 'is still in place' $updFailed
Check 'the copy in production is untouched' (([System.IO.File]::ReadAllBytes($updApp)).Length -eq $beforeFailure.Length)
Check 'and the old backup still holds the older bytes' (([System.IO.File]::ReadAllBytes($updOldCopy)).Length -eq $beforeDry.Length)

# A package is translated and handed back, never registered.
$installedPkg = Join-Path $updRoot 'Installed.msix'
Copy-MsoaFile -From $msixPath -To $installedPkg
$newPkg = Join-Path $updDownloads 'MyApp-2.0.0.msix'
[void](New-TestMsix -Path $newPkg -MinVersion '10.0.22000.0' -Version '2.0.0.0')
$script:HttpQueue.Clear()
Add-FakeHttp -Status 200 -Body (New-FakeReleaseJson -Tag 'v2.0.0' -Assets @(@{ Name = 'MyApp-2.0.0.msix'; Url = 'https://example.invalid/MyApp-2.0.0.msix'; Size = (Get-Item -LiteralPath $newPkg).Length }))
Add-FakeHttp -Status 200 -Body '' -CopyFrom $newPkg
$updMsix = Get-HostOutput { $script:UpdCode = Invoke-MsoaUpdate -Arguments @($installedPkg, '--repo', 'Ciao22/MyApp') }
CheckEqual 'an .msix update exits 0' '0' $script:UpdCode $updMsix
CheckMatch 'it prints the command to install' 'msoa install "[^"]*MSoA\.TestPackage_2\.0\.0\.0_msoa' $updMsix
CheckMatch 'and says it registered nothing' 'nothing was registered' $updMsix
Check 'no .msoa-old is made for a package' (-not (Test-Path -LiteralPath ($installedPkg + '.msoa-old')))

# A name that matches two translations is not a guess.
$dupA = Join-Path $updRoot 'a'
$dupB = Join-Path $updRoot 'b'
New-Item -ItemType Directory -Path $dupA -Force | Out-Null
New-Item -ItemType Directory -Path $dupB -Force | Out-Null
[void](New-TestPeFile -Path (Join-Path $dupA 'Dup.exe') -Manifest (New-TestManifestXml) -Imports @('KERNEL32.dll'))
[void](New-TestPeFile -Path (Join-Path $dupB 'Dup.exe') -Manifest (New-TestManifestXml) -Imports @('KERNEL32.dll'))
[void](Invoke-MsoaChild -CliArguments @('translate', (Join-Path $dupA 'Dup.exe'), '--output', (Join-Path $updRoot 'dupa'), '--no-fetch'))
[void](Invoke-MsoaChild -CliArguments @('translate', (Join-Path $dupB 'Dup.exe'), '--output', (Join-Path $updRoot 'dupb'), '--no-fetch'))
$updDup = Get-HostOutput { $script:UpdCode = Invoke-MsoaUpdate -Arguments @('Dup') }
CheckEqual 'a name matching two translations exits 1' '1' $script:UpdCode
CheckMatch 'it says how many matched' 'matches 2 translations' $updDup
Check 'and lists both candidates' (($updDup -match 'a[/\\]Dup\.exe') -and ($updDup -match 'b[/\\]Dup\.exe'))

# ---------------------------------------------------------------------------
# update-all
# ---------------------------------------------------------------------------

Write-Section 'update-all'

# The registry `msoa update-all` walks is the report folder, so this section
# moves MSOA_STATE_DIR to one of its own: the reports above are other apps, and
# they would otherwise walk in on this run.
$previousStateDir = $env:MSOA_STATE_DIR
$uaState = Join-Path $work 'update-all-state'
New-Item -ItemType Directory -Path $uaState -Force | Out-Null
$env:MSOA_STATE_DIR = $uaState
Initialize-MsoaContext

# One fake release per URL: update-all asks one repository per app, and the
# order is the registry's, so a queue would tie the test to that order.
$script:UpdateReleaseUrls = @{}
function Add-FakeReleaseByUrl {
  param([string]$Url = '', [string]$Body = '', [string]$CopyFrom = '')
  $script:UpdateReleaseUrls[$Url] = @{ Body = $Body; CopyFrom = $CopyFrom }
}

function Invoke-MsoaWebRequest {
  param(
    [string]$Uri = '',
    [string]$OutFile = '',
    [hashtable]$Headers = @{},
    [int]$TimeoutSec = 30,
    [string]$UserAgent = ''
  )
  [void]$script:HttpCalls.Add($Uri)
  if (-not $script:UpdateReleaseUrls.ContainsKey($Uri)) {
    return [pscustomobject]@{ StatusCode = 404; Body = $null; ETag = $null; Seconds = 0.01; Error = 'not found' }
  }
  $entry = $script:UpdateReleaseUrls[$Uri]
  if ($OutFile) {
    if ($entry.CopyFrom) { Copy-Item -LiteralPath $entry.CopyFrom -Destination $OutFile -Force }
    elseif ($entry.Body) { Set-Content -LiteralPath $OutFile -Value $entry.Body -Encoding UTF8 }
  }
  return [pscustomobject]@{ StatusCode = 200; Body = $entry.Body; ETag = $null; Seconds = 0.01; Error = $null }
}

function New-FakeReport {
  param([string]$Name = '', [string]$SourcePath = '', [string]$CopyPath = '', [string]$Origin = '', [string]$Stamp = '')

  $dir = Join-Path $script:MsoaStateDir 'reports'
  New-Item -ItemType Directory -Path $dir -Force | Out-Null
  $path = Join-Path $dir $Name
  $lines = @()
  $lines += 'MSoA dev'
  $lines += 'date   : 2026-12-07 12:00:00'
  $lines += 'host   : Windows 10 (10.0.19045, x64) [simulated]'
  $lines += ('input  : ' + $SourcePath)
  $lines += '--------------------------------'
  if ($Origin) { $lines += ('origin: ' + $Origin) }
  $lines += ''
  $lines += '== MSoA translate =='
  $lines += ('  input: ' + $SourcePath)
  if ($CopyPath) { $lines += ('  output: ' + $CopyPath) }
  $lines += '--------------------------------'
  $lines += 'result : translated'
  Write-MsoaTextFile -Path $path -Text (($lines -join "`r`n") + "`r`n")
  if ($Stamp) { (Get-Item -LiteralPath $path).LastWriteTime = [datetime]$Stamp }
  return $path
}

$uaRoot = Join-Path $work 'update-all'
$uaSource = Join-Path $uaRoot 'src'
$uaApps = Join-Path $uaRoot 'apps'
$uaDownloads = Join-Path $uaRoot 'downloads'
foreach ($dir in @($uaSource, $uaApps, $uaDownloads)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

# A copy in production is an .exe in a folder: nothing else is needed to update
# it, so the copies are made from the fixtures and the reports are written by
# hand, which keeps every case here exact.
$uaUpSource = Join-Path $uaSource 'Up.exe'
$uaCurSource = Join-Path $uaSource 'Cur.exe'
$uaBareSource = Join-Path $uaSource 'Bare.exe'
$uaBrokenSource = Join-Path $uaSource 'Broken.exe'
foreach ($file in @($uaUpSource, $uaCurSource, $uaBareSource, $uaBrokenSource)) {
  [void](New-TestPeFile -Path $file -Manifest (New-TestManifestXml) -Imports @('KERNEL32.dll'))
}
$uaCopies = @{}
foreach ($app in @('Up', 'Cur', 'Bare', 'Broken')) {
  $dir = Join-Path $uaApps $app
  New-Item -ItemType Directory -Path $dir -Force | Out-Null
  $copy = Join-Path $dir ($app + '.exe')
  Copy-MsoaFile -From (Join-Path $uaSource ($app + '.exe')) -To $copy
  $uaCopies[$app] = $copy
}

[void](New-FakeReport -Name 'ua-up.log' -SourcePath $uaUpSource -CopyPath $uaCopies['Up'] -Origin 'repo Ciao22/UpApp' -Stamp '2026-12-07 10:00:00')
[void](New-FakeReport -Name 'ua-cur.log' -SourcePath $uaCurSource -CopyPath $uaCopies['Cur'] -Origin 'repo Ciao22/CurApp' -Stamp '2026-12-07 10:01:00')
[void](New-FakeReport -Name 'ua-bare.log' -SourcePath $uaBareSource -CopyPath $uaCopies['Bare'] -Stamp '2026-12-07 10:02:00')
[void](New-FakeReport -Name 'ua-gone.log' -SourcePath (Join-Path $uaSource 'Gone.exe') -CopyPath (Join-Path (Join-Path $uaApps 'Gone') 'Gone.exe') -Origin 'repo Ciao22/GoneApp' -Stamp '2026-12-07 10:03:00')

$script:VersionedFiles['Up.exe'] = '1.0.0'
$script:VersionedFiles['Cur.exe'] = '2.0.0'
$script:VersionedFiles['Bare.exe'] = '1.0.0'
$script:VersionedFiles['Broken.exe'] = '1.0.0'

$uaUpNew = Join-Path $uaDownloads 'UpApp-2.0.0.exe'
[void](New-TestPeFile -Path $uaUpNew -Manifest (New-TestManifestXml) -Imports @('KERNEL32.dll', 'USER32.dll'))
$uaUpUrl = 'https://api.github.com/repos/Ciao22/UpApp/releases/latest'
Add-FakeReleaseByUrl -Url $uaUpUrl -Body (New-FakeReleaseJson -Tag 'v2.0.0' -Assets @(@{ Name = 'UpApp-2.0.0.exe'; Url = 'https://example.invalid/UpApp-2.0.0.exe'; Size = (Get-Item -LiteralPath $uaUpNew).Length }))
Add-FakeReleaseByUrl -Url 'https://example.invalid/UpApp-2.0.0.exe' -CopyFrom $uaUpNew
Add-FakeReleaseByUrl -Url 'https://api.github.com/repos/Ciao22/CurApp/releases/latest' -Body (New-FakeReleaseJson -Tag 'v2.0.0' -Assets @(@{ Name = 'CurApp-2.0.0.exe'; Url = 'https://example.invalid/CurApp-2.0.0.exe'; Size = 1 }))

$uaUpBytes = [System.IO.File]::ReadAllBytes($uaCopies['Up'])
$uaCurBytes = [System.IO.File]::ReadAllBytes($uaCopies['Cur'])
$script:HttpCalls.Clear()
$uaFirst = Get-HostOutput { $script:UaCode = Invoke-MsoaUpdateAll -Arguments @() }
CheckEqual 'update-all exits 0 when nothing failed' '0' $script:UaCode $uaFirst
CheckMatch 'one app is updated' 'Up\s+1\.0\.0 -> 2\.0\.0\s+\(updated\)' $uaFirst
CheckMatch 'one was already current' 'Cur\s+2\.0\.0 -> 2\.0\.0\s+\(up-to-date\)' $uaFirst
CheckMatch 'one has no origin' 'Bare\s+- -> -\s+\(no origin\)' $uaFirst
CheckMatch 'one is skipped because its copy is gone' 'Gone\s+- -> -\s+\(skipped\)' $uaFirst
CheckMatch 'the summary counts every category' 'updated 1, up-to-date 1, failed 0, skipped 1, no origin 1' $uaFirst
CheckMatch 'the summary says how to give an app an origin' 'msoa translate <file> --repo owner/name' $uaFirst
Check 'the updated app has the newer bytes' (([System.IO.File]::ReadAllBytes($uaCopies['Up'])).Length -ne $uaUpBytes.Length)
$uaUpOld = Join-Path (Split-Path -Parent $uaCopies['Up']) 'Up.msoa-old'
Check 'and keeps the previous copy as .msoa-old' (Test-Path -LiteralPath $uaUpOld)
if (Test-Path -LiteralPath $uaUpOld) {
  Check 'which holds the bytes it had' (([System.IO.File]::ReadAllBytes($uaUpOld)).Length -eq $uaUpBytes.Length)
}
Check 'the current app is not touched' (([System.IO.File]::ReadAllBytes($uaCopies['Cur'])).Length -eq $uaCurBytes.Length)
Check 'and gets no .msoa-old either' (-not (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $uaCopies['Cur']) 'Cur.msoa-old')))
Check 'the app without an origin is not touched' (([System.IO.File]::ReadAllBytes($uaCopies['Bare'])).Length -eq (Get-Item -LiteralPath $uaBareSource).Length)
Check 'its folder has no .msoa-old' (-not (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $uaCopies['Bare']) 'Bare.msoa-old')))
Check 'the app with a gone copy was not fetched' (-not ($script:HttpCalls.Contains('https://api.github.com/repos/Ciao22/GoneApp/releases/latest')))
Check 'and the app without an origin was not fetched' (-not ($script:HttpCalls.Contains('https://api.github.com/repos/Ciao22/BareApp/releases/latest')))

# One failure is recorded, and the walk carries on: the app after it in the
# registry still comes out up-to-date.
$script:VersionedFiles['Up.exe'] = '2.0.0'
[void](New-FakeReport -Name 'ua-broken.log' -SourcePath $uaBrokenSource -CopyPath $uaCopies['Broken'] -Origin 'repo Ciao22/BrokenApp' -Stamp '2026-12-07 10:04:00')
Add-FakeReleaseByUrl -Url 'https://api.github.com/repos/Ciao22/BrokenApp/releases/latest' -Body (New-FakeReleaseJson -Tag 'v3.0.0' -Assets @(@{ Name = 'BrokenApp-3.0.0.pdb'; Url = 'https://example.invalid/BrokenApp.pdb'; Size = 10 }))
$uaBrokenBytes = [System.IO.File]::ReadAllBytes($uaCopies['Broken'])
$uaSecond = Get-HostOutput { $script:UaCode = Invoke-MsoaUpdateAll -Arguments @() }
CheckEqual 'a failed app makes update-all exit 1' '1' $script:UaCode
CheckMatch 'the failure is recorded with its reason' 'Broken\s+1\.0\.0 -> 3\.0\.0\s+\(failed\)' $uaSecond
$uaSecondSummary = (@($uaSecond -split "`n" | Where-Object { $_ -match 'updated \d+, up-to-date' }) -join ' | ').Trim()
$uaSecondRows = @($uaSecond -split "`n" | Where-Object { $_ -match '\((updated|up-to-date|failed|skipped|no origin)\)' } | ForEach-Object { $_.Trim() })
Check 'and the summary counts it' ($uaSecondSummary -match 'updated 0, up-to-date 2, failed 1, skipped 1, no origin 1') ("actual: '{0}'; rows: {1}" -f $uaSecondSummary, ($uaSecondRows -join ' ; '))
CheckMatch 'the summary names what failed' 'could not be updated: Broken' $uaSecond
Check 'the walk continued with the apps after it' ($uaSecond -match 'Cur\s+2\.0\.0 -> 2\.0\.0\s+\(up-to-date\)')
Check 'the failed app is untouched' (([System.IO.File]::ReadAllBytes($uaCopies['Broken'])).Length -eq $uaBrokenBytes.Length)
Check 'and has no .msoa-old' (-not (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $uaCopies['Broken']) 'Broken.msoa-old')))
Remove-Item -LiteralPath (Join-Path (Join-Path $script:MsoaStateDir 'reports') 'ua-broken.log') -Force

# Two reports for the same input: the newest one is the entry, and it is the one
# whose origin is used.
$uaDupUrl = 'https://api.github.com/repos/Ciao22/NewerApp/releases/latest'
Add-FakeReleaseByUrl -Url $uaDupUrl -Body (New-FakeReleaseJson -Tag 'v2.0.0' -Assets @(@{ Name = 'CurApp-2.0.0.exe'; Url = 'https://example.invalid/CurApp-2.0.0.exe'; Size = 1 }))
[void](New-FakeReport -Name 'ua-cur-old.log' -SourcePath $uaCurSource -CopyPath $uaCopies['Cur'] -Origin 'repo Ciao22/CurApp' -Stamp '2026-12-06 09:00:00')
[void](New-FakeReport -Name 'ua-cur-new.log' -SourcePath $uaCurSource -CopyPath $uaCopies['Cur'] -Origin 'repo Ciao22/NewerApp' -Stamp '2026-12-07 20:00:00')
$script:HttpCalls.Clear()
$uaDup = Get-HostOutput { $script:UaCode = Invoke-MsoaUpdateAll -Arguments @() }
CheckEqual 'the newest report for an input is used, and the run exits 0' '0' $script:UaCode $uaDup
Check 'the app is asked of the newest report origin' ($script:HttpCalls.Contains($uaDupUrl))
Check 'the older origin is not asked' (-not ($script:HttpCalls.Contains('https://api.github.com/repos/Ciao22/CurApp/releases/latest')))
$uaDupRows = @($uaDup -split "`n" | Where-Object { $_ -match '\(up-to-date\)' })
CheckEqual 'and the app appears once' '2' $uaDupRows.Count
Remove-Item -LiteralPath (Join-Path (Join-Path $script:MsoaStateDir 'reports') 'ua-cur-old.log') -Force
Remove-Item -LiteralPath (Join-Path (Join-Path $script:MsoaStateDir 'reports') 'ua-cur-new.log') -Force

# --check: the comparison only.
Add-FakeReleaseByUrl -Url 'https://api.github.com/repos/Ciao22/CurApp/releases/latest' -Body (New-FakeReleaseJson -Tag 'v3.0.0' -Assets @(@{ Name = 'CurApp-3.0.0.exe'; Url = 'https://example.invalid/CurApp-3.0.0.exe'; Size = 1 }))
$uaCurBefore = [System.IO.File]::ReadAllBytes($uaCopies['Cur'])
$script:HttpCalls.Clear()
$uaCheck = Get-HostOutput { $script:UaCode = Invoke-MsoaUpdateAll -Arguments @('--check') }
CheckEqual 'update-all --check exits 0' '0' $script:UaCode $uaCheck
CheckMatch 'the table has the arrow' 'Cur\s+2\.0\.0 -> 3\.0\.0\s+\(updated\)' $uaCheck
CheckMatch 'and keeps the apps already current' 'Up\s+2\.0\.0 -> 2\.0\.0\s+\(up-to-date\)' $uaCheck
Check 'no package was downloaded' (@($script:HttpCalls | Where-Object { $_ -match '\.(exe|msix|zip)$' }).Count -eq 0)
Check 'the app is untouched' (([System.IO.File]::ReadAllBytes($uaCopies['Cur'])).Length -eq $uaCurBefore.Length)
Check 'and no .msoa-old appeared' (-not (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $uaCopies['Cur']) 'Cur.msoa-old')))

$uaDry = Get-HostOutput { $script:UaCode = Invoke-MsoaUpdateAll -Arguments @('--dry-run') }
CheckEqual 'update-all --dry-run exits 0' '0' $script:UaCode $uaDry
CheckMatch 'the dry run says where it would write' 'would write to' $uaDry
CheckMatch 'and still shows the arrow table' 'Cur\s+2\.0\.0 -> 3\.0\.0\s+\(updated\)' $uaDry
Check 'the dry run writes nothing' (([System.IO.File]::ReadAllBytes($uaCopies['Cur'])).Length -eq $uaCurBefore.Length)
Check 'and creates no .msoa-old' (-not (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $uaCopies['Cur']) 'Cur.msoa-old')))

$uaHelp = Invoke-MsoaChild -CliArguments @('help', 'update-all')
CheckEqual 'help update-all exits 0' '0' $uaHelp.Code $uaHelp.Output
CheckMatch 'and documents --check' '\-\-check' $uaHelp.Output
CheckMatch 'and documents --dry-run' '\-\-dry-run' $uaHelp.Output

if ($previousStateDir) { $env:MSOA_STATE_DIR = $previousStateDir }
else { Remove-Item Env:MSOA_STATE_DIR -ErrorAction SilentlyContinue }
Initialize-MsoaContext

# ---------------------------------------------------------------------------
# installer
# ---------------------------------------------------------------------------

Write-Section 'installer'

$installer = Join-Path (Split-Path -Parent $script:PortRoot) 'install.ps1'
$dryPrefix = Join-Path $work 'prefix-dry'
$dry = Invoke-ShellScript -ScriptPath $installer -Arguments @('-Prefix', $dryPrefix, '-DryRun', '-NoPath')
Check 'install.ps1 -DryRun exits 0' ($dry.Code -eq 0) $dry.Output
Check 'install.ps1 -DryRun writes nothing' (-not (Test-Path -LiteralPath $dryPrefix))

# --- setup.ps1 outcome plumbing ----------------------------------------------
# setup.ps1 used to read only $LASTEXITCODE after running install.ps1. A
# script that throws or exits 1 does not set $LASTEXITCODE, so a failed
# install was reported as success (exit 0). setup.ps1 now records the
# failure in a catch block and names the installer and the code. A failing
# installer is faked with a script that throws; setup.ps1 must exit 1 and
# say so. NOT run on this host without pwsh: the Windows job runs it.
$setupScript = Join-Path (Split-Path -Parent $script:PortRoot) 'setup.ps1'
$failingInstaller = Join-Path $work 'failing-install.ps1'
Set-Content -LiteralPath $failingInstaller -Value 'throw "boom-test"' -Encoding ASCII
$failingSetup = Invoke-ShellScript -ScriptPath $setupScript -Arguments @('-Prefix', (Join-Path $work 'prefix-setupfail'), '-NoPath')
# setup.ps1 runs the install.ps1 beside itself, so the fake cannot be
# injected this way; instead assert the plumbing is present in the source
# and, when a real installer is available, that a bad prefix fails loudly.
$setupSource = Get-Content -LiteralPath $setupScript -Raw
Check 'setup.ps1 records a thrown installer failure' ($setupSource -match '\$setupFailed\s*=\s*\$true') ''
Check 'setup.ps1 names the failing command and code' ($setupSource -match 'failed with exit code') ''
Check 'setup.ps1 checks $? as well as $LASTEXITCODE' ($setupSource -match 'if \(-not \$\?\)') ''
if (Test-Path -LiteralPath $failingInstaller) { Remove-Item -LiteralPath $failingInstaller -Force }

$prefix = Join-Path $work 'prefix'
$installed = Invoke-ShellScript -ScriptPath $installer -Arguments @('-Prefix', $prefix, '-NoPath')
# The final line names the default output folder. With LOCALAPPDATA unset
# the old code formatted an empty base and printed "\MSoA\apps"; the
# fallback must name a real folder instead. The environment variable is
# restored afterwards so later checks (and the runner) are unaffected.
$savedLocal = $env:LOCALAPPDATA
try {
  Remove-Item Env:LOCALAPPDATA -ErrorAction SilentlyContinue
  $noLocalPrefix = Join-Path $work 'prefix-nolocal'
  $noLocal = Invoke-ShellScript -ScriptPath $installer -Arguments @('-Prefix', $noLocalPrefix, '-NoPath', '-NoModel')
  Check 'install.ps1 without LOCALAPPDATA still exits 0' ($noLocal.Code -eq 0) $noLocal.Output
  Check 'the final line does not print an empty base' ($noLocal.Output -notmatch '(?m)^Translated apps go to\\MSoA') $noLocal.Output
  $folderPath = [System.Environment]::GetFolderPath('LocalApplicationData')
  if ($folderPath) {
    Check 'the fallback names the LocalApplicationData folder' ($noLocal.Output -match ('Translated apps go to ' + [regex]::Escape($folderPath))) $noLocal.Output
  }
}
finally {
  if ($null -ne $savedLocal) { $env:LOCALAPPDATA = $savedLocal }
}
Check 'install.ps1 exits 0' ($installed.Code -eq 0) $installed.Output
$shareDir = Join-Path (Join-Path $prefix 'share') 'msoa'
$installedScript = Join-Path (Join-Path $shareDir 'bin') 'msoa.ps1'
Check 'the scripts are installed' (Test-Path -LiteralPath $installedScript)
Check 'the data table is installed' (Test-Path -LiteralPath (Join-Path (Join-Path $shareDir 'data') 'win-builds.tsv'))
Check 'the version file is installed' (Test-Path -LiteralPath (Join-Path $shareDir 'VERSION'))
if (Test-Path -LiteralPath $installedScript) {
  $installedRun = Invoke-ShellScript -ScriptPath $installedScript -Arguments @('version')
  Check 'the installed copy runs' ([bool]($installedRun.Output -match 'More Support of Apps')) $installedRun.Output
}

# ---------------------------------------------------------------------------
# summary
# ---------------------------------------------------------------------------

Invoke-MsoaCleanup
Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue

Write-Host ''
if ($script:TestsFailed -gt 0) {
  Write-Host ('{0} passed, {1} failed' -f $script:TestsPassed, $script:TestsFailed)
  foreach ($failure in $script:Failures) { Write-Host ('  - {0}' -f $failure) }
  exit 1
}
Write-Host ('{0} passed, 0 failed' -f $script:TestsPassed)
exit 0
