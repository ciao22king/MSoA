# MSoA for Windows — entry point.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File msoa.ps1 <command>
#
# bin\msoa.cmd is the same thing with the flags already applied.

# No param block on purpose: PowerShell binds a bare "--" (msoa run app -- args)
# against declared parameters and refuses the whole command line. $args takes
# every argument as typed, which is exactly what a command line port needs.
$argumentsPassed = @($args)

$ErrorActionPreference = 'Stop'

if ($PSVersionTable.PSVersion.Major -lt 2) {
  [Console]::Error.WriteLine('msoa: needs Windows PowerShell 2.0 or newer (Windows XP SP3 and everything after it)')
  exit 78
}

# The PSScriptRoot variable is a PowerShell 3.0 one; the invocation definition
# is the script's own path on the 2.0 that Windows XP and a stock Windows 7 run.
$script:MsoaScriptPath = $MyInvocation.MyCommand.Definition
if (-not $script:MsoaScriptPath) { $script:MsoaScriptPath = $MyInvocation.MyCommand.Path }
$script:MsoaBinDir = Split-Path -Parent $script:MsoaScriptPath
$script:MsoaRoot = Split-Path -Parent $script:MsoaBinDir

$libraryDirectory = Join-Path $script:MsoaRoot 'lib'
if (-not (Test-Path -LiteralPath $libraryDirectory)) {
  [Console]::Error.WriteLine('msoa: installation looks incomplete (missing ' + $libraryDirectory + ')')
  [Console]::Error.WriteLine('msoa: reinstall with:')
  [Console]::Error.WriteLine('      irm https://raw.githubusercontent.com/ciao22king/MSoA/main/install.ps1 | iex')
  exit 78
}

foreach ($library in (Get-ChildItem -LiteralPath $libraryDirectory -Filter '*.ps1' | Sort-Object -Property Name)) {
  . $library.FullName
}

try {
  Initialize-MsoaContext
  $code = Invoke-MsoaMain -Arguments $argumentsPassed
  exit $code
}
catch {
  [Console]::Error.WriteLine(('msoa: {0}' -f $_.Exception.Message))
  exit 1
}
finally {
  Invoke-MsoaCleanup
}
