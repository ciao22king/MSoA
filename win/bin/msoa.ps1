# MSoA for Windows — entry point.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File msoa.ps1 <command>
#
# bin\msoa.cmd is the same thing with the flags already applied.

param(
  [Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments = @()
)

$ErrorActionPreference = 'Stop'

$script:MsoaBinDir = $PSScriptRoot
$script:MsoaRoot = Split-Path -Parent $PSScriptRoot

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
  $code = Invoke-MsoaMain -Arguments $Arguments
  exit $code
}
catch {
  [Console]::Error.WriteLine(('msoa: {0}' -f $_.Exception.Message))
  exit 1
}
finally {
  Invoke-MsoaCleanup
}
