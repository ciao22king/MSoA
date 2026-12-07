# MSoA for Windows — the compatibility shim ("start the app even when a DLL is
# not on this PC").
#
# Windows stops an app before main() with "The code execution cannot proceed
# because <DLL> was not found" when a DLL in its import table is missing, and
# with "The procedure entry point <name> could not be located" when the DLL is
# there but does not export what the app asks for. The macOS side answers the
# same problem with a stub dylib (55-shim.sh); this is the Windows half.
#
# The Windows loader searches the application's own folder before System32, so a
# DLL written next to the executable wins without patching a single byte of the
# app: the stub carries the imports' names in its export table, every entry
# points at a function that returns zero, and the app starts. Nothing else about
# the app changes, so msoa revert-shim is a file delete, not an undo log.
#
# Two honest limits, both reported rather than hidden:
#   * a stub cannot implement anything: the feature that needs the DLL returns
#     zero (NULL) instead of working, exactly like the macOS stub
#   * on 32-bit x86 a stdcall import expects the callee to pop its arguments and
#     a stub cannot know how many there are. 64-bit code passes arguments in
#     registers and has no such problem, which is why the x64 and arm64 stubs are
#     the ones MSoA recommends.
#
# No compiler is involved: the stub is a PE file written byte by byte here, so
# this works on the Windows XP SP3 and stock Windows 7 machines the port targets,
# where no build tools exist at all.

# ---------------------------------------------------------------------------
# the stub's machine code
# ---------------------------------------------------------------------------

# Get-MsoaStubCode <machine> — the body of the one stub every export points at:
# zero the return register, zero xmm0 (the floating-point return register) and
# return the way the platform's calling convention expects.
function Get-MsoaStubCode {
  param([string]$Machine = 'x64')

  switch ($Machine) {
    'x86' { return [byte[]](0x33, 0xC0, 0xC3) }                        # xor eax,eax; ret
    'arm64' { return [byte[]](0x00, 0x00, 0x80, 0xD2, 0x00, 0xE4, 0x00, 0x4F, 0xC0, 0x03, 0x5F, 0xD6) } # mov x0,#0; movi v0.16b,#0; ret
  }
  # x64: xorps xmm0,xmm0; xor eax,eax; ret
  return [byte[]](0x0F, 0x57, 0xC0, 0x33, 0xC0, 0xC3)
}

# Get-MsoaEntryCode <machine> — the DLL entry point. It returns TRUE, which is
# what DllMain must answer for DLL_PROCESS_ATTACH to succeed: a stub whose entry
# point returned zero would make the loader refuse the whole DLL.
function Get-MsoaEntryCode {
  param([string]$Machine = 'x64')

  switch ($Machine) {
    'x86' { return [byte[]](0xB8, 0x01, 0x00, 0x00, 0x00, 0xC3) }             # mov eax,1; ret
    'arm64' { return [byte[]](0x20, 0x00, 0x80, 0xD2, 0xC0, 0x03, 0x5F, 0xD6) } # mov x0,#1; ret
  }
  # x64: mov eax,1; ret
  return [byte[]](0xB8, 0x01, 0x00, 0x00, 0x00, 0xC3)
}

function ConvertTo-MsoaStubArch {
  param([string]$Machine = '')

  switch ($Machine) {
    'x86' { return 'x86' }
    'arm64' { return 'arm64' }
    'x64' { return 'x64' }
  }
  return ''
}

# ---------------------------------------------------------------------------
# the stub DLL, written byte by byte
# ---------------------------------------------------------------------------

# New-MsoaStubDllBytes — a PE32+ (or PE32) DLL exporting <Names> and answering
# the ordinals in <Ordinals>, every entry pointing at the same NULL stub.
#
# Layout: one section holds the code, the export directory, the three export
# arrays and the strings in that order, so every RVA is computed once from one
# offset table. A second, tiny .reloc section with a single absolute entry keeps
# the image loadable at any base, which is what a DYNAMICBASE image needs.
function New-MsoaStubDllBytes {
  param(
    [string]$Machine = 'x64',
    [string]$DllName = 'msoa-stub.dll',
    [string[]]$Names = @(),
    [int[]]$Ordinals = @()
  )

  $is64 = ($Machine -ne 'x86')
  $machineValue = 0x8664
  if ($Machine -eq 'x86') { $machineValue = 0x014c }
  elseif ($Machine -eq 'arm64') { $machineValue = 0xaa64 }

  $exports = New-Object System.Collections.ArrayList
  foreach ($name in $Names) {
    if (-not $name) { continue }
    $known = $false
    foreach ($existing in $exports) {
      if ($existing -ceq $name) { $known = $true; break }
    }
    if (-not $known) { [void]$exports.Add($name) }
  }
  $maxOrdinal = 0
  foreach ($ordinal in $Ordinals) {
    $value = [int]$ordinal
    if ($value -gt 0 -and $value -lt 65536 -and $value -gt $maxOrdinal) { $maxOrdinal = $value }
  }

  # Names answer through AddressOfNames; ordinals answer by position, so the
  # function table has to reach the highest ordinal the app imports.
  $functionCount = $exports.Count
  if ($maxOrdinal -gt $functionCount) { $functionCount = $maxOrdinal }
  if ($functionCount -lt 1) { $functionCount = 1 }

  $text = New-Object System.Collections.ArrayList
  $entry = Get-MsoaEntryCode $Machine
  foreach ($byte in $entry) { [void]$text.Add([byte]$byte) }
  while (($text.Count % 4) -ne 0) { [void]$text.Add([byte]0) }
  $stubOffset = $text.Count
  $stub = Get-MsoaStubCode $Machine
  foreach ($byte in $stub) { [void]$text.Add([byte]$byte) }
  while (($text.Count % 4) -ne 0) { [void]$text.Add([byte]0) }

  $exportOffset = $text.Count
  for ($i = 0; $i -lt 40; $i++) { [void]$text.Add([byte]0) }

  $functionsOffset = $text.Count
  for ($i = 0; $i -lt ($functionCount * 4); $i++) { [void]$text.Add([byte]0) }

  $ordinalsOffset = $text.Count
  for ($i = 0; $i -lt ($exports.Count * 2); $i++) { [void]$text.Add([byte]0) }

  $namesOffset = $text.Count
  for ($i = 0; $i -lt ($exports.Count * 4); $i++) { [void]$text.Add([byte]0) }

  $dllNameOffset = $text.Count
  foreach ($character in $DllName.ToCharArray()) { [void]$text.Add([byte][char]$character) }
  [void]$text.Add([byte]0)

  $designators = @()
  foreach ($name in $exports) {
    $designators += $text.Count
    foreach ($character in ([string]$name).ToCharArray()) { [void]$text.Add([byte][char]$character) }
    [void]$text.Add([byte]0)
  }

  while (($text.Count % 0x200) -ne 0) { [void]$text.Add([byte]0) }
  $textRaw = $text.Count

  $textRva = 0x1000
  $relocRva = 0x2000
  $peOffset = 0x80
  $optionalSize = 224
  if ($is64) { $optionalSize = 240 }
  $sectionTable = $peOffset + 4 + 20 + $optionalSize
  $headers = 0x200
  $relocRaw = 0x200
  $relocPtr = $headers + $textRaw
  $size = $relocPtr + $relocRaw
  $bytes = New-Object 'byte[]' $size
  for ($i = 0; $i -lt $bytes.Length; $i++) { $bytes[$i] = 0 }

  $bytes[0] = 0x4d
  $bytes[1] = 0x5a
  [Array]::Copy([BitConverter]::GetBytes([uint32]$peOffset), 0, $bytes, 0x3c, 4)
  $bytes[$peOffset] = 0x50
  $bytes[$peOffset + 1] = 0x45

  $coff = $peOffset + 4
  $characteristics = 0x2102
  if ($is64) { $characteristics = 0x2022 }
  [Array]::Copy([BitConverter]::GetBytes([uint16]$machineValue), 0, $bytes, $coff, 2)
  [Array]::Copy([BitConverter]::GetBytes([uint16]2), 0, $bytes, ($coff + 2), 2)
  [Array]::Copy([BitConverter]::GetBytes([uint16]$optionalSize), 0, $bytes, ($coff + 16), 2)
  [Array]::Copy([BitConverter]::GetBytes([uint16]$characteristics), 0, $bytes, ($coff + 18), 2)

  $optional = $coff + 20
  $magic = 0x10b
  if ($is64) { $magic = 0x20b }
  [Array]::Copy([BitConverter]::GetBytes([uint16]$magic), 0, $bytes, $optional, 2)
  $bytes[$optional + 2] = 14
  [Array]::Copy([BitConverter]::GetBytes([uint32]$textRaw), 0, $bytes, ($optional + 4), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]$relocRaw), 0, $bytes, ($optional + 8), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]$textRva), 0, $bytes, ($optional + 16), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]$textRva), 0, $bytes, ($optional + 20), 4)

  $sectionAlignment = 32
  $fileAlignment = 36
  $osVersion = 40
  $subsystemVersion = 48
  $sizeOfImage = 56
  $sizeOfHeaders = 60
  $subsystemOffset = 68
  $dllCharacteristics = 70
  $loaderFlags = 88
  $rvaCountOffset = 92
  $dataDirectory = 96
  if ($is64) {
    $osVersion = 40
    $subsystemVersion = 48
    $sizeOfImage = 56
    $sizeOfHeaders = 60
    $subsystemOffset = 68
    $dllCharacteristics = 70
    $loaderFlags = 104
    $rvaCountOffset = 108
    $dataDirectory = 112
    [Array]::Copy([BitConverter]::GetBytes([uint64]0x180000000), 0, $bytes, ($optional + 24), 8)
  }
  else {
    [Array]::Copy([BitConverter]::GetBytes([uint32]0x10000000), 0, $bytes, ($optional + 28), 4)
    [Array]::Copy([BitConverter]::GetBytes([uint32]$relocRva), 0, $bytes, ($optional + 24), 4)
  }

  [Array]::Copy([BitConverter]::GetBytes([uint32]0x1000), 0, $bytes, ($optional + $sectionAlignment), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]0x200), 0, $bytes, ($optional + $fileAlignment), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint16]6), 0, $bytes, ($optional + $osVersion), 2)
  [Array]::Copy([BitConverter]::GetBytes([uint16]6), 0, $bytes, ($optional + $subsystemVersion), 2)
  [Array]::Copy([BitConverter]::GetBytes([uint32]0x3000), 0, $bytes, ($optional + $sizeOfImage), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]$headers), 0, $bytes, ($optional + $sizeOfHeaders), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint16]3), 0, $bytes, ($optional + $subsystemOffset), 2)
  [Array]::Copy([BitConverter]::GetBytes([uint16]0x0140), 0, $bytes, ($optional + $dllCharacteristics), 2)

  if ($is64) {
    [Array]::Copy([BitConverter]::GetBytes([uint64]0x100000), 0, $bytes, ($optional + 72), 8)
    [Array]::Copy([BitConverter]::GetBytes([uint64]0x1000), 0, $bytes, ($optional + 80), 8)
    [Array]::Copy([BitConverter]::GetBytes([uint64]0x100000), 0, $bytes, ($optional + 88), 8)
    [Array]::Copy([BitConverter]::GetBytes([uint64]0x1000), 0, $bytes, ($optional + 96), 8)
  }
  else {
    [Array]::Copy([BitConverter]::GetBytes([uint32]0x100000), 0, $bytes, ($optional + 72), 4)
    [Array]::Copy([BitConverter]::GetBytes([uint32]0x1000), 0, $bytes, ($optional + 76), 4)
    [Array]::Copy([BitConverter]::GetBytes([uint32]0x100000), 0, $bytes, ($optional + 80), 4)
    [Array]::Copy([BitConverter]::GetBytes([uint32]0x1000), 0, $bytes, ($optional + 84), 4)
  }
  [Array]::Copy([BitConverter]::GetBytes([uint32]0), 0, $bytes, ($optional + $loaderFlags), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]16), 0, $bytes, ($optional + $rvaCountOffset), 4)

  # data directory 0: the export table; data directory 5: the base relocations
  [Array]::Copy([BitConverter]::GetBytes([uint32]($textRva + $exportOffset)), 0, $bytes, ($optional + $dataDirectory), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]40), 0, $bytes, ($optional + $dataDirectory + 4), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]$relocRva), 0, $bytes, ($optional + $dataDirectory + 40), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]12), 0, $bytes, ($optional + $dataDirectory + 44), 4)

  # .text: code, export directory, export arrays and strings
  $textHeader = $sectionTable
  foreach ($character in '.text'.ToCharArray()) { $bytes[$textHeader] = [byte][char]$character; $textHeader++ }
  $textHeader = $sectionTable
  [Array]::Copy([BitConverter]::GetBytes([uint32]$textRaw), 0, $bytes, ($textHeader + 8), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]$textRva), 0, $bytes, ($textHeader + 12), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]$textRaw), 0, $bytes, ($textHeader + 16), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]$headers), 0, $bytes, ($textHeader + 20), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]0x60000020), 0, $bytes, ($textHeader + 36), 4)

  # .reloc: a single IMAGE_REL_BASED_ABSOLUTE entry, which tells the loader the
  # image has nothing to fix up and may still be placed anywhere
  $relocHeader = $sectionTable + 40
  foreach ($character in '.reloc'.ToCharArray()) { $bytes[$relocHeader] = [byte][char]$character; $relocHeader++ }
  $relocHeader = $sectionTable + 40
  [Array]::Copy([BitConverter]::GetBytes([uint32]12), 0, $bytes, ($relocHeader + 8), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]$relocRva), 0, $bytes, ($relocHeader + 12), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]$relocRaw), 0, $bytes, ($relocHeader + 16), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]$relocPtr), 0, $bytes, ($relocHeader + 20), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]0x42000040), 0, $bytes, ($relocHeader + 36), 4)

  for ($i = 0; $i -lt $text.Count; $i++) { $bytes[$headers + $i] = [byte]$text[$i] }
  [Array]::Copy([BitConverter]::GetBytes([uint32]$textRva), 0, $bytes, $relocPtr, 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]12), 0, $bytes, ($relocPtr + 4), 4)

  # the export directory, now that every RVA is known
  $directory = $headers + $exportOffset
  [Array]::Copy([BitConverter]::GetBytes([uint32]($textRva + $dllNameOffset)), 0, $bytes, ($directory + 12), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]1), 0, $bytes, ($directory + 16), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]$functionCount), 0, $bytes, ($directory + 20), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]$exports.Count), 0, $bytes, ($directory + 24), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]($textRva + $functionsOffset)), 0, $bytes, ($directory + 28), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]($textRva + $namesOffset)), 0, $bytes, ($directory + 32), 4)
  [Array]::Copy([BitConverter]::GetBytes([uint32]($textRva + $ordinalsOffset)), 0, $bytes, ($directory + 36), 4)

  for ($i = 0; $i -lt $functionCount; $i++) {
    [Array]::Copy([BitConverter]::GetBytes([uint32]($textRva + $stubOffset)), 0,
      $bytes, ($headers + $functionsOffset + ($i * 4)), 4)
  }
  for ($i = 0; $i -lt $exports.Count; $i++) {
    [Array]::Copy([BitConverter]::GetBytes([uint32]($textRva + $designators[$i])), 0,
      $bytes, ($headers + $namesOffset + ($i * 4)), 4)
    [Array]::Copy([BitConverter]::GetBytes([uint16]$i), 0,
      $bytes, ($headers + $ordinalsOffset + ($i * 2)), 2)
  }

  return $bytes
}

# Write-MsoaStubDll — write the stub and give it a valid PE checksum.
function Write-MsoaStubDll {
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [string]$Machine = 'x64',
    [string]$DllName = '',
    [string[]]$Names = @(),
    [int[]]$Ordinals = @()
  )

  if (-not $DllName) { $DllName = [System.IO.Path]::GetFileName($Path) }
  $bytes = New-MsoaStubDllBytes -Machine $Machine -DllName $DllName -Names $Names -Ordinals $Ordinals
  $parent = Split-Path -Parent $Path
  if ($parent -and -not (Test-Path -LiteralPath $parent)) {
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
  }
  [System.IO.File]::WriteAllBytes($Path, $bytes)
  [void](Update-MsoaPeChecksum -Path $Path)
  return $Path
}

# ---------------------------------------------------------------------------
# planning
# ---------------------------------------------------------------------------

# Get-MsoaShimTargets — one entry per imported DLL that is not on this PC, with
# the functions the app asks it for. OnlyNames narrows the set to the DLLs a
# caller already knows are still missing.
function Get-MsoaShimTargets {
  param($Pe = $null, $Libraries = @(), [string[]]$OnlyNames = @())

  $targets = New-Object System.Collections.ArrayList
  if (-not $Pe) { return , $targets }

  $missing = New-Object System.Collections.ArrayList
  foreach ($library in $Libraries) {
    if (-not $library) { continue }
    if ($library.State -ne 'missing') { continue }
    if ($OnlyNames.Count -gt 0 -and -not ($OnlyNames -contains $library.Name)) { continue }
    if (-not ($missing -contains $library.Name)) { [void]$missing.Add($library.Name) }
  }

  foreach ($name in $missing) {
    $detail = $null
    foreach ($entry in @($Pe.ImportDetails)) {
      if ($entry -and $entry.Name -ieq $name) { $detail = $entry; break }
    }
    if (-not $detail) { continue }

    $functions = New-Object System.Collections.ArrayList
    $ordinals = New-Object System.Collections.ArrayList
    foreach ($function in @($detail.Functions)) {
      if (-not $function) { continue }
      if ($function.Name) { [void]$functions.Add([string]$function.Name) }
      elseif ($function.Ordinal -gt 0) { [void]$ordinals.Add([int]$function.Ordinal) }
    }

    [void]$targets.Add(@{
        Name      = $name
        Functions = @($functions)
        Ordinals  = @($ordinals)
        Total     = ($functions.Count + $ordinals.Count)
      })
  }
  return , $targets
}

# Get-MsoaShimRecordPath — the manifest beside an executable.
function Get-MsoaShimRecordPath {
  param([Parameter(Mandatory = $true)][string]$ExePath)
  $directory = Split-Path -Parent $ExePath
  $base = [System.IO.Path]::GetFileNameWithoutExtension($ExePath)
  return (Join-Path $directory ($base + '.msoa-shim'))
}

# ---------------------------------------------------------------------------
# writing the manifest
# ---------------------------------------------------------------------------

# Write-MsoaShimRecord — the plan as data: a TAB-separated list revert-shim
# reads, and the same thing as schema-1 JSON for scripts and bug reports.
function Write-MsoaShimRecord {
  param(
    [Parameter(Mandatory = $true)][string]$ExePath,
    [string]$Machine = 'x64',
    $Targets = @(),
    [bool]$Verified = $false
  )

  $text = Join-Path (Split-Path -Parent $ExePath) ((([System.IO.Path]::GetFileNameWithoutExtension($ExePath))) + '.msoa-shim')
  $json = $text + '.json'
  $lines = New-Object System.Collections.ArrayList
  [void]$lines.Add('# generated by msoa: stub DLLs and the functions they answer for')
  $libraries = New-Object System.Collections.ArrayList
  $symbols = New-Object System.Collections.ArrayList

  foreach ($target in $Targets) {
    if (-not $target) { continue }
    [void]$lines.Add(('library' + "`t" + $target.Name))
    $functions = New-Object System.Collections.ArrayList
    foreach ($function in @($target.Functions)) {
      if (-not $function) { continue }
      [void]$lines.Add(('function' + "`t" + $target.Name + "`t" + $function))
      [void]$functions.Add([string]$function)
      [void]$symbols.Add(($target.Name + '!' + $function))
    }
    foreach ($ordinal in @($target.Ordinals)) {
      [void]$lines.Add(('ordinal' + "`t" + $target.Name + "`t" + $ordinal))
      [void]$symbols.Add(($target.Name + '!#' + $ordinal))
    }
    [void]$libraries.Add(@{
        name      = $target.Name
        stub      = $target.Name
        functions = @($functions)
        ordinals  = @($target.Ordinals)
      })
  }

  Write-MsoaTextFile -Path $text -Text (($lines -join "`r`n") + "`r`n")

  $document = @{
    schema       = 1
    generator    = ('msoa {0}' -f $script:MsoaVersion)
    app          = $ExePath
    architecture = $Machine
    host         = (Get-MsoaHostDescription)
    trace        = $false
    verified     = $Verified
    libraries    = @($libraries)
    symbols      = @($symbols)
  }
  Write-MsoaTextFile -Path $json -Text (ConvertTo-MsoaJson -Value $document)
  return $text
}

# ---------------------------------------------------------------------------
# emitting the source form
# ---------------------------------------------------------------------------

# Write-MsoaShimSource — what a toolchain needs to build the stub for real.
#
# MSoA writes the stub PE byte by byte and needs no compiler, so this is not the
# source MSoA used: it is the form that is useful to a real toolchain — one
# module definition file per library, naming the exports and the ordinals the
# stub actually answers on, plus an index and a note saying what the folder is.
function Write-MsoaShimSource {
  param(
    [Parameter(Mandatory = $true)][string]$Directory,
    $Targets = @()
  )

  $index = New-Object System.Collections.ArrayList
  $written = 0
  foreach ($target in $Targets) {
    if (-not $target) { continue }
    $dllName = [string]$target.Name
    if (-not $dllName) { continue }
    $stem = [System.IO.Path]::GetFileNameWithoutExtension($dllName)
    if (-not $stem) { $stem = $dllName }
    $definition = $stem + '.def'

    # The stub numbers its named exports from 1, in the order it writes them,
    # so the module definition file has to number them the same way or a
    # rebuilt DLL would answer on different ordinals than the stub did.
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('LIBRARY ' + $dllName)
    [void]$lines.Add('EXPORTS')
    $ordinal = 0
    $seen = @()
    foreach ($function in @($target.Functions)) {
      if (-not $function) { continue }
      if ($seen -contains $function) { continue }
      $seen += $function
      $ordinal = $ordinal + 1
      [void]$lines.Add(('  {0} @{1}' -f $function, $ordinal))
    }
    if ($ordinal -eq 0) {
      [void]$lines.Add('  ; the app imports ordinal numbers only: there is no name to export')
    }
    Write-MsoaTextFile -Path (Join-Path $Directory $definition) -Text (($lines -join "`r`n") + "`r`n")
    [void]$index.Add(($dllName + "`t" + $definition + "`t" + $target.Total))
    $written = $written + 1
  }

  Write-MsoaTextFile -Path (Join-Path $Directory 'index.tsv') -Text (($index -join "`r`n") + "`r`n")

  $note = @'
MSoA shim --emit-source

This folder holds what a toolchain needs to rebuild the DLLs MSoA stubbed. It
is not the source MSoA used: MSoA writes the stub PE byte by byte, so no
compiler is involved in anything it does.

  <library>.def   a module definition file: LIBRARY <name>, then EXPORTS with one
                  "name @ordinal" line per export, numbered the way the stub
                  answers
  index.tsv       library, definition file, symbol count - three TAB separated
                  columns, no header

Build one with a toolchain that reads .def files and drop the result next to
the app. The stubs MSoA wrote are beside the executable too, and the
.msoa-shim record there lists them: "msoa revert-shim" removes those stubs and
leaves this folder alone.
'@
  Write-MsoaTextFile -Path (Join-Path $Directory 'README.txt') -Text ($note + "`r`n")
  return $written
}

# ---------------------------------------------------------------------------
# applying
# ---------------------------------------------------------------------------

# Read-MsoaShimLibraries — the library names a manifest records.
function Read-MsoaShimLibraries {
  param([Parameter(Mandatory = $true)][string]$RecordPath)

  $names = New-Object System.Collections.ArrayList
  if (-not (Test-Path -LiteralPath $RecordPath -PathType Leaf)) { return , $names }
  foreach ($line in (Get-Content -LiteralPath $RecordPath -ErrorAction SilentlyContinue)) {
    if (-not $line) { continue }
    if ($line.StartsWith('#')) { continue }
    $parts = $line -split "`t"
    if ($parts.Count -lt 2) { continue }
    if ($parts[0] -ne 'library') { continue }
    if ($parts[1] -and -not ($names -contains $parts[1])) { [void]$names.Add($parts[1]) }
  }
  return , $names
}

# Invoke-MsoaShimForExe — stub every import the loader cannot satisfy.
#
# Returns a record the caller reports: the targets, how many were built, whether
# the stubs verify (each one exports what the app asks for) and which
# destinations were left alone because a real DLL already lives there.
function Invoke-MsoaShimForExe {
  param(
    [Parameter(Mandatory = $true)][string]$ExePath,
    [Parameter(Mandatory = $true)][string]$Directory,
    [switch]$DryRun,
    [string[]]$OnlyNames = @()
  )

  $result = @{
    Built      = 0
    Verified   = $false
    Targets    = @()
    Symbols    = 0
    Machine    = ''
    Skipped    = @()
    Everything = $false
  }

  $pe = Read-MsoaPeInfo -Path $ExePath
  if (-not $pe.Valid) { throw ("not a Windows executable: {0}" -f $ExePath) }
  $machine = ConvertTo-MsoaStubArch $pe.MachineName
  if (-not $machine) { $machine = 'x64' }
  $result.Machine = $machine

  $libraries = Get-MsoaDependencyStates -Imports $pe.Imports -ExePath $ExePath
  $targets = Get-MsoaShimTargets -Pe $pe -Libraries $libraries -OnlyNames $OnlyNames
  if ($targets.Count -eq 0) {
    $result.Everything = $true
    return $result
  }
  $result.Targets = @($targets)

  Write-MsoaField 'shim libraries' $targets.Count
  $total = 0
  foreach ($target in $targets) { $total = $total + $target.Total }
  Write-MsoaField 'shim symbols' $total

  $record = Get-MsoaShimRecordPath -ExePath $ExePath
  $known = @(Read-MsoaShimLibraries -RecordPath $record)

  foreach ($target in $targets) {
    Write-MsoaNote ('missing: {0} ({1} imported function(s))' -f $target.Name, $target.Total)
  }

  if ($DryRun) {
    Write-MsoaNote 'dry run: nothing was written'
    Write-MsoaNote 'would write one stub DLL per missing library next to the app, exporting'
    Write-MsoaNote 'every imported function as a stub that returns zero'
    return $result
  }

  $skipped = New-Object System.Collections.ArrayList
  $built = New-Object System.Collections.ArrayList
  $verified = $true
  foreach ($target in $targets) {
    $destination = Join-Path $Directory $target.Name
    $recorded = $known -contains $target.Name
    if ((Test-Path -LiteralPath $destination -PathType Leaf) -and -not $recorded) {
      Write-MsoaWarn ('{0} already exists here and MSoA did not write it: left alone' -f $target.Name)
      [void]$skipped.Add($target.Name)
      continue
    }
    if (-not (Test-Path -LiteralPath $Directory)) {
      New-Item -ItemType Directory -Path $Directory -Force | Out-Null
    }
    try {
      [void](Write-MsoaStubDll -Path $destination -Machine $machine `
          -DllName $target.Name -Names $target.Functions -Ordinals $target.Ordinals)
    }
    catch {
      Write-MsoaWarn ('could not write the stub for {0}: {1}' -f $target.Name, $_.Exception.Message)
      [void]$skipped.Add($target.Name)
      continue
    }
    $result.Built = $result.Built + 1
    $result.Symbols = $result.Symbols + $target.Total
    [void]$built.Add($target)
    Write-MsoaOk ('wrote {0} ({1} stub symbol(s))' -f $target.Name, $target.Total)

    # Verify the way the loader would: does the file export what the app asks
    # for? A stub that misses a name is the failure MSoA exists to avoid.
    $exports = Read-MsoaPeExports -Path $destination
    if (-not $exports.Valid) {
      Write-MsoaWarn ('{0} does not read back as a PE file ({1})' -f $target.Name, $exports.Error)
      $verified = $false
      continue
    }
    foreach ($function in @($target.Functions)) {
      if (-not $function) { continue }
      if (-not ($exports.Names -contains $function)) {
        Write-MsoaWarn ('{0} does not export {1}' -f $target.Name, $function)
        $verified = $false
      }
    }
    foreach ($ordinal in @($target.Ordinals)) {
      $index = [int]$ordinal - $exports.Base
      if ($index -lt 0 -or $index -ge $exports.Count) {
        Write-MsoaWarn ('{0} has no entry for ordinal {1}' -f $target.Name, $ordinal)
        $verified = $false
      }
    }
  }

  $result.Skipped = @($skipped)
  if ($result.Built -gt 0) {
    # Only the stubs actually written are recorded, so a later revert-shim does
    # not delete a file MSoA never created.
    [void](Write-MsoaShimRecord -ExePath $ExePath -Machine $machine -Targets $built -Verified $verified)
  }
  $result.Verified = ($verified -and $result.Built -gt 0)

  if ($result.Built -gt 0) {
    Write-MsoaOk ('{0} stub DLL(s), {1} symbol(s) answered with zero' -f $result.Built, $result.Symbols)
    if ($result.Verified) {
      Write-MsoaOk 'verified: every stub exports what the app asks it for'
    }
    Write-MsoaWarn 'stubs return zero: the app now starts, but whatever uses those functions will not work'
    if ($machine -eq 'x86') {
      Write-MsoaNote 'on 32-bit x86 a stdcall import also expects the callee to pop its arguments; a stub cannot know that'
    }
  }
  if ($result.Built -eq 0 -and $skipped.Count -gt 0) {
    Write-MsoaWarn 'nothing was stubbed: every missing library already has a file MSoA did not write'
  }
  return $result
}

# Invoke-MsoaRevertShimFor — remove the stubs one manifest records.
function Invoke-MsoaRevertShimFor {
  param([Parameter(Mandatory = $true)][string]$RecordPath)

  $directory = Split-Path -Parent $RecordPath
  $libraries = Read-MsoaShimLibraries -RecordPath $RecordPath
  $removed = 0
  foreach ($name in $libraries) {
    $file = Join-Path $directory $name
    if (Test-Path -LiteralPath $file -PathType Leaf) {
      Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
      $removed = $removed + 1
      Write-MsoaOk ('removed {0}' -f $name)
    }
  }
  foreach ($extra in @($RecordPath, ($RecordPath + '.json'))) {
    if (Test-Path -LiteralPath $extra) { Remove-Item -LiteralPath $extra -Force -ErrorAction SilentlyContinue }
  }
  return $removed
}

# ---------------------------------------------------------------------------
# commands
# ---------------------------------------------------------------------------

function Invoke-MsoaShim {
  param([string[]]$Arguments = @())

  # --emit-source takes a directory, and saying so is clearer than letting the
  # flat parser pick up the next word as if it were a path.
  $emitSource = ''
  for ($i = 0; $i -lt $Arguments.Count; $i++) {
    if ($Arguments[$i] -ine '--emit-source') { continue }
    if ($i + 1 -ge $Arguments.Count -or $Arguments[$i + 1].StartsWith('-')) {
      Stop-Msoa '--emit-source needs a directory: msoa shim <app.exe> [--dry-run] [--emit-source DIR]'
    }
    $emitSource = $Arguments[$i + 1]
  }

  $parsed = Get-MsoaParseOptions -Arguments $Arguments -ValueOptions @('--emit-source') -FlagOptions @('--dry-run', '-n')
  if ($parsed.Positional.Count -eq 0) {
    Stop-Msoa 'usage: msoa shim <app.exe> [--dry-run] [--emit-source DIR]'
  }
  if (-not $emitSource) { $emitSource = Get-MsoaOption $parsed.Options '--emit-source' }
  if ($parsed.Positional.Count -gt 1) { Stop-Msoa 'shim takes one app' }
  Assert-MsoaWindows 'msoa shim'

  $path = Resolve-MsoaPath $parsed.Positional[0]
  if (-not (Test-Path -LiteralPath $path)) {
    Stop-Msoa ("cannot find {0}" -f $parsed.Positional[0])
  }
  if (Test-Path -LiteralPath $path -PathType Container) {
    $found = @(Get-ChildItem -LiteralPath $path -Filter '*.exe' -ErrorAction SilentlyContinue |
        Where-Object { -not $_.PSIsContainer })
    if ($found.Count -ne 1) {
      Stop-Msoa ('a folder needs exactly one .exe to shim: {0} holds {1}' -f $path, $found.Count)
    }
    $path = $found[0].FullName
  }

  $dryRun = (Test-MsoaOption $parsed.Options '--dry-run') -or (Test-MsoaOption $parsed.Options '-n')

  Write-MsoaHeading 'MSoA shim'
  Write-MsoaField 'host' (Get-MsoaHostDescription)
  Write-MsoaField 'app' $path

  $result = Invoke-MsoaShimForExe -ExePath $path -Directory (Split-Path -Parent $path) -DryRun:$dryRun

  if ($result.Everything) {
    Write-MsoaOk 'every DLL this app imports exists on this PC'
    if ($emitSource) { Write-MsoaNote 'there is no stub to describe, so nothing was emitted' }
    return 0
  }

  # --emit-source is output on top of the stubs, never instead of them: the
  # record, the stub DLLs and revert-shim do not change.
  if ($emitSource) {
    $emitDirectory = Resolve-MsoaPath $emitSource
    if ($dryRun) {
      Write-MsoaNote ('dry run: a .def per stub, index.tsv and README.txt would be written to {0}' -f $emitDirectory)
      Write-MsoaNote 'dry run: nothing was written, and that folder was not created'
    }
    elseif ($result.Built -eq 0) {
      Write-MsoaNote ('no stub was written, so nothing was emitted to {0}' -f $emitDirectory)
    }
    else {
      $described = @()
      foreach ($item in @($result.Targets)) {
        if (-not $item) { continue }
        if (@($result.Skipped) -contains $item.Name) { continue }
        $described += $item
      }
      if ($described.Count -gt 0) {
        [void](Write-MsoaShimSource -Directory $emitDirectory -Targets $described)
        Write-MsoaOk ('source for {0} library step(s) written to {1}' -f $described.Count, $emitDirectory)
        Write-MsoaNote 'module definition files, index.tsv and README.txt: the shape a toolchain needs, not what MSoA did'
      }
    }
  }

  if ($dryRun -or $result.Built -eq 0) { return 0 }

  Write-MsoaHeading 'Result'
  Write-MsoaField 'stub DLLs' $result.Built
  Write-MsoaField 'stub symbols' $result.Symbols
  Write-MsoaField 'manifest' (Get-MsoaShimRecordPath -ExePath $path)
  Write-MsoaLine ''
  Write-MsoaLine '  Start it and try the feature you need. The stubs answer with zero,'
  Write-MsoaLine '  so the rest runs and whatever needs the missing DLL does not.'
  Write-MsoaLine ('  Undo with:  msoa revert-shim ' + (Quote-MsoaArg $path))
  return 0
}

function Invoke-MsoaRevertShim {
  param([string[]]$Arguments = @())

  $parsed = Get-MsoaParseOptions -Arguments $Arguments -FlagOptions @()
  if ($parsed.Positional.Count -eq 0) {
    Stop-Msoa 'usage: msoa revert-shim <app.exe|folder>'
  }
  $path = Resolve-MsoaPath $parsed.Positional[0]
  if (-not (Test-Path -LiteralPath $path)) {
    Stop-Msoa ("cannot find {0}" -f $parsed.Positional[0])
  }

  $records = New-Object System.Collections.ArrayList
  if (Test-Path -LiteralPath $path -PathType Container) {
    foreach ($file in @(Get-ChildItem -LiteralPath $path -Filter '*.msoa-shim' -ErrorAction SilentlyContinue |
          Where-Object { -not $_.PSIsContainer })) {
      [void]$records.Add($file.FullName)
    }
  }
  else {
    $record = Get-MsoaShimRecordPath -ExePath $path
    if (Test-Path -LiteralPath $record) { [void]$records.Add($record) }
  }

  Write-MsoaHeading 'MSoA revert-shim'
  if ($records.Count -eq 0) {
    Write-MsoaWarn ('no .msoa-shim record near {0}: nothing MSoA stubbed here' -f $path)
    return 1
  }

  $removed = 0
  foreach ($record in $records) {
    $removed = $removed + (Invoke-MsoaRevertShimFor -RecordPath $record)
  }
  if ($removed -eq 0) {
    Write-MsoaWarn 'the record named no stub that is still there'
    return 1
  }
  Write-MsoaOk ('{0} stub DLL(s) removed' -f $removed)
  return 0
}

# Write-MsoaShimState — what a shim left behind, for inspect and scan.
function Write-MsoaShimState {
  param([Parameter(Mandatory = $true)][string]$ExePath)

  $json = (Get-MsoaShimRecordPath -ExePath $ExePath) + '.json'
  if (-not (Test-Path -LiteralPath $json -PathType Leaf)) { return $false }
  Write-MsoaStep 'shim'
  $document = $null
  try {
    $document = ConvertFrom-MsoaJson -Text (Read-MsoaTextFile -Path $json)
  }
  catch {
    Write-MsoaWarn ('{0} is not readable JSON' -f [System.IO.Path]::GetFileName($json))
    return $true
  }
  $libraries = @(Get-MsoaJsonProperty -Data $document -Name 'libraries')
  $symbols = @(Get-MsoaJsonProperty -Data $document -Name 'symbols')
  $verified = Get-MsoaJsonProperty -Data $document -Name 'verified'
  Write-MsoaField 'manifest' $json
  Write-MsoaField 'architecture' ([string](Get-MsoaJsonProperty -Data $document -Name 'architecture'))
  Write-MsoaField 'stub DLLs' $libraries.Count
  Write-MsoaField 'stub symbols' $symbols.Count
  Write-MsoaField 'verified' ([string]$verified)
  foreach ($library in $libraries) {
    $name = [string](Get-MsoaJsonProperty -Data $library -Name 'name')
    $functions = @(Get-MsoaJsonProperty -Data $library -Name 'functions')
    if ($name) { Write-MsoaNote ('{0} ({1} function(s))' -f $name, $functions.Count) }
  }
  Write-MsoaNote ('undo with: msoa revert-shim ' + (Quote-MsoaArg $ExePath))
  return $true
}
