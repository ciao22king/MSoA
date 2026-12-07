# MSoA for Windows — where a replacement DLL is looked for.
#
# `msoa translate` satisfies a missing import before it tells the app about it:
# first a copy that is already on this machine, then an open-source release
# (75-fetch.ps1), and only then a warning. This command prints the first half of
# that order — the folders, what is in each one, and how to add another — so a
# user with a build to drop somewhere can see where it belongs.
#
# The list comes from Get-MsoaLibraryRoots, which is also what the lookup
# itself uses: this command cannot show a folder the search would not read.

# Get-MsoaDllCount — .dll files under a folder, two levels deep at most. A pack
# is a small tree by design, and walking a huge folder to answer one question is
# not worth the wait.
function Get-MsoaDllCount {
  param([string]$Root = '', [int]$Depth = 2)

  if (-not $Root) { return 0 }
  $count = 0
  $level = @($Root)
  # Not $depth: PowerShell variable names are case-insensitive, so a loop
  # counter called $depth would overwrite the $Depth parameter.
  for ($step = 0; $step -le $Depth; $step++) {
    $next = @()
    foreach ($directory in $level) {
      if (-not (Test-Path -LiteralPath $directory -PathType Container)) { continue }
      foreach ($file in @(Get-ChildItem -LiteralPath $directory -Filter '*.dll' -ErrorAction SilentlyContinue)) {
        if (-not $file.PSIsContainer) { $count = $count + 1 }
      }
      if ($step -eq $Depth) { continue }
      foreach ($item in @(Get-ChildItem -LiteralPath $directory -ErrorAction SilentlyContinue)) {
        if ($item.PSIsContainer) { $next += $item.FullName }
      }
    }
    $level = $next
    if ($level.Count -eq 0) { break }
  }
  return $count
}

function Invoke-MsoaLibraries {
  param([string[]]$Arguments = @())

  if ($Arguments.Count -gt 0) {
    Stop-Msoa ('libraries takes no arguments (got: {0})' -f ($Arguments -join ' '))
  }

  $pathValue = $env:MSOA_LIBRARY_PATH
  $roots = Get-MsoaLibraryRoots
  $pack = Get-MsoaLibraryPackDir

  Write-MsoaHeading 'MSoA libraries'
  if ($pathValue) {
    Write-MsoaField 'MSOA_LIBRARY_PATH' $pathValue
  }
  else {
    Write-MsoaField 'MSOA_LIBRARY_PATH' 'not set'
  }
  Write-MsoaLine ''

  Write-MsoaLine '  looked in, in this order, before anything is downloaded:'
  foreach ($root in $roots) {
    if (-not $root) { continue }
    if (Test-Path -LiteralPath $root -PathType Container) {
      $count = Get-MsoaDllCount -Root $root
      if ($count -eq 1) { Write-MsoaLine ('  [ok] {0}  (1 .dll)' -f $root) }
      else { Write-MsoaLine ('  [ok] {0}  ({1} .dll)' -f $root, $count) }
    }
    else {
      Write-MsoaLine ('  [ ]  {0}  (missing)' -f $root)
      Write-MsoaNote ('create it with: mkdir "{0}"' -f $root)
    }
  }
  Write-MsoaLine ''

  if ($pack -and (Test-Path -LiteralPath $pack -PathType Container)) {
    Write-MsoaNote ('{0} is where a fetched build is kept' -f $pack)
  }
  else {
    Write-MsoaNote ('{0} is where a fetched build would be kept' -f $pack)
  }
  Write-MsoaNote 'a copy found in one of these folders wins: nothing is downloaded when it matches'
  Write-MsoaLine ''
  Write-MsoaLine '  Add a folder:    set MSOA_LIBRARY_PATH=C:\path'
  Write-MsoaLine '  Several:         set MSOA_LIBRARY_PATH=C:\one;D:\two   (; between them)'
  Write-MsoaLine '  Download none:   msoa translate <app> --no-fetch'
  return 0
}
