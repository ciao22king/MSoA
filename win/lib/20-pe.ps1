# MSoA for Windows — the PE format.
#
# A Windows executable declares, in its own header, which Windows it was linked
# for, which CPU it needs, whether it needs the .NET runtime and which DLLs it
# imports. That header is the closest thing Windows has to the Mach-O `minos`
# MSoA lowers on macOS, and it is what `msoa inspect` reads and `msoa translate`
# rewrites.
#
# Everything here is plain byte arithmetic, so it works the same on Windows and
# on the Linux runner the tests use.

# ---------------------------------------------------------------------------
# byte readers (little-endian, bounds checked)
# ---------------------------------------------------------------------------

function Get-MsoaUInt16 {
  param([byte[]]$Bytes, [int]$Offset)
  if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { return 0 }
  return [BitConverter]::ToUInt16($Bytes, $Offset)
}

function Get-MsoaUInt32 {
  param([byte[]]$Bytes, [int]$Offset)
  if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { return [uint32]0 }
  return [BitConverter]::ToUInt32($Bytes, $Offset)
}

function Get-MsoaAsciiZ {
  param([byte[]]$Bytes, [int]$Offset, [int]$Max = 260)
  if ($Offset -lt 0 -or $Offset -ge $Bytes.Length) { return '' }
  $sb = New-Object System.Text.StringBuilder
  $end = [Math]::Min($Bytes.Length, $Offset + $Max)
  for ($i = $Offset; $i -lt $end; $i++) {
    if ($Bytes[$i] -eq 0) { break }
    [void]$sb.Append([char]$Bytes[$i])
  }
  return $sb.ToString()
}

# ConvertFrom-MsoaRva — a relative virtual address to a file offset, or -1.
function ConvertFrom-MsoaRva {
  param($Sections, [uint32]$Rva)
  if ($Rva -eq 0) { return -1 }
  foreach ($section in $Sections) {
    $size = [Math]::Max([int]$section.VirtualSize, [int]$section.SizeOfRawData)
    if ($size -le 0) { continue }
    if ($Rva -ge $section.VirtualAddress -and $Rva -lt ($section.VirtualAddress + $size)) {
      return [int]($section.PointerToRawData + ($Rva - $section.VirtualAddress))
    }
  }
  return -1
}

function Get-MsoaMachineName {
  param([uint16]$Machine)
  switch ($Machine) {
    0x014c { return 'x86' }
    0x8664 { return 'x64' }
    0xaa64 { return 'arm64' }
    0x01c0 { return 'arm' }
    0x01c4 { return 'arm' }
    0x0200 { return 'ia64' }
  }
  return ('unknown (0x{0:x4})' -f $Machine)
}

function Get-MsoaSubsystemName {
  param([uint16]$Subsystem)
  switch ($Subsystem) {
    2 { return 'gui' }
    3 { return 'console' }
    9 { return 'windows-ce' }
    10 { return 'efi' }
  }
  return ('unknown ({0})' -f $Subsystem)
}

# ---------------------------------------------------------------------------
# reading
# ---------------------------------------------------------------------------

# Read-MsoaPeInfo <path> — the header, the imports and the embedded manifest.
function Read-MsoaPeInfo {
  param([Parameter(Mandatory = $true)][string]$Path)

  $info = [ordered]@{
    Path              = $Path
    Valid             = $false
    Size              = 0
    Magic             = 0
    Is64Bit           = $false
    Machine           = 0
    MachineName       = 'unknown'
    Characteristics   = 0
    Subsystem         = 0
    SubsystemName     = ''
    OsVersion         = ''
    ImageVersion      = ''
    SubsystemVersion  = ''
    Checksum          = 0
    IsDotNet          = false
    IsSigned          = false
    Imports           = @()
    Sections          = @()
    Manifest          = $null
    ManifestSource    = 'none'
    ManifestOffset    = -1
    ManifestSize      = 0
    Error             = ''
  }

  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    $info.Error = 'not a file'
    return [pscustomobject]$info
  }

  $bytes = [System.IO.File]::ReadAllBytes($Path)
  $info.Size = $bytes.Length
  if ($bytes.Length -lt 64 -or $bytes[0] -ne 0x4d -or $bytes[1] -ne 0x5a) {
    $info.Error = 'no MZ header'
    return [pscustomobject]$info
  }

  $peOffset = [int](Get-MsoaUInt32 $bytes 0x3c)
  if ($peOffset -le 0 -or ($peOffset + 24) -gt $bytes.Length) {
    $info.Error = 'no PE header'
    return [pscustomobject]$info
  }
  if ($bytes[$peOffset] -ne 0x50 -or $bytes[$peOffset + 1] -ne 0x45) {
    $info.Error = 'no PE signature'
    return [pscustomobject]$info
  }

  $info.Valid = $true
  $coff = $peOffset + 4
  $info.Machine = Get-MsoaUInt16 $bytes $coff
  $info.MachineName = Get-MsoaMachineName $info.Machine
  $sectionCount = [int](Get-MsoaUInt16 $bytes ($coff + 2))
  $optionalSize = [int](Get-MsoaUInt16 $bytes ($coff + 16))
  $info.Characteristics = Get-MsoaUInt16 $bytes ($coff + 18)

  $optional = $coff + 20
  $info.Magic = Get-MsoaUInt16 $bytes $optional
  $info.Is64Bit = ($info.Magic -eq 0x20b)

  $osOffset = 38
  $subsystemOffset = 46
  $dataDirOffset = 96
  if ($info.Is64Bit) {
    $osOffset = 40
    $subsystemOffset = 48
    $dataDirOffset = 112
  }

  $majorOs = Get-MsoaUInt16 $bytes ($optional + $osOffset)
  $minorOs = Get-MsoaUInt16 $bytes ($optional + $osOffset + 2)
  $majorImage = Get-MsoaUInt16 $bytes ($optional + $osOffset + 4)
  $minorImage = Get-MsoaUInt16 $bytes ($optional + $osOffset + 6)
  $majorSub = Get-MsoaUInt16 $bytes ($optional + $subsystemOffset)
  $minorSub = Get-MsoaUInt16 $bytes ($optional + $subsystemOffset + 2)

  $info.OsVersion = ('{0}.{1}' -f $majorOs, $minorOs)
  $info.ImageVersion = ('{0}.{1}' -f $majorImage, $minorImage)
  $info.SubsystemVersion = ('{0}.{1}' -f $majorSub, $minorSub)
  $info.Subsystem = Get-MsoaUInt16 $bytes ($optional + 68)
  $info.SubsystemName = Get-MsoaSubsystemName $info.Subsystem
  $info.Checksum = Get-MsoaUInt32 $bytes ($optional + 64)

  $rvaCount = [int](Get-MsoaUInt32 $bytes ($optional + $dataDirOffset - 4))
  $dirs = @()
  for ($i = 0; $i -lt [Math]::Min($rvaCount, 16); $i++) {
    $entry = $optional + $dataDirOffset + ($i * 8)
    $dirs += [pscustomobject]@{
      Rva  = Get-MsoaUInt32 $bytes $entry
      Size = Get-MsoaUInt32 $bytes ($entry + 4)
    }
  }

  $sections = @()
  $sectionTable = $optional + $optionalSize
  for ($i = 0; $i -lt $sectionCount; $i++) {
    $s = $sectionTable + ($i * 40)
    if (($s + 40) -gt $bytes.Length) { break }
    $sections += [pscustomobject]@{
      Name             = (Get-MsoaAsciiZ $bytes $s 8)
      VirtualSize      = Get-MsoaUInt32 $bytes ($s + 8)
      VirtualAddress   = Get-MsoaUInt32 $bytes ($s + 12)
      SizeOfRawData    = Get-MsoaUInt32 $bytes ($s + 16)
      PointerToRawData = Get-MsoaUInt32 $bytes ($s + 20)
    }
  }
  $info.Sections = $sections

  if ($dirs.Count -gt 4 -and $dirs[4].Size -gt 0) { $info.IsSigned = $true }
  if ($dirs.Count -gt 14 -and $dirs[14].Size -gt 0) { $info.IsDotNet = $true }

  # Imports: the DLL names the loader has to resolve before main() runs.
  $imports = New-Object System.Collections.ArrayList
  if ($dirs.Count -gt 1 -and $dirs[1].Rva -gt 0) {
    $offset = ConvertFrom-MsoaRva $sections $dirs[1].Rva
    if ($offset -ge 0) {
      for ($i = 0; $i -lt 512; $i++) {
        $descriptor = $offset + ($i * 20)
        if (($descriptor + 20) -gt $bytes.Length) { break }
        $nameRva = Get-MsoaUInt32 $bytes ($descriptor + 12)
        if ($nameRva -eq 0) { break }
        $nameOffset = ConvertFrom-MsoaRva $sections $nameRva
        if ($nameOffset -lt 0) { break }
        $name = Get-MsoaAsciiZ $bytes $nameOffset 260
        if (-not $name) { break }
        [void]$imports.Add($name)
      }
    }
  }
  $info.Imports = @($imports)

  # Manifest: an embedded resource (RT_MANIFEST = 24) wins over a sidecar file.
  $resource = $null
  if ($dirs.Count -gt 2 -and $dirs[2].Rva -gt 0) {
    $resource = Get-MsoaManifestResource $bytes $sections $dirs[2].Rva
  }
  if ($resource) {
    $info.Manifest = $resource.Xml
    $info.ManifestSource = 'resource'
    $info.ManifestOffset = $resource.FileOffset
    $info.ManifestSize = $resource.Size
  }
  else {
    $sidecar = $Path + '.manifest'
    if (-not (Test-Path -LiteralPath $sidecar -PathType Leaf)) {
      $sidecar = [System.IO.Path]::ChangeExtension($Path, '.manifest')
      if ($sidecar -eq $Path) { $sidecar = $Path + '.manifest' }
    }
    if (Test-Path -LiteralPath $sidecar -PathType Leaf) {
      $text = [System.IO.File]::ReadAllText($sidecar)
      if ($text -match '<assembly') {
        $info.Manifest = $text
        $info.ManifestSource = 'sidecar'
      }
    }
  }

  return [pscustomobject]$info
}

# Get-MsoaResourceEntries — one resource directory level.
function Get-MsoaResourceEntries {
  param([byte[]]$Bytes, [int]$Base, [int]$DirOffset)
  $list = @()
  $named = Get-MsoaUInt16 $Bytes ($Base + $DirOffset + 12)
  $ids = Get-MsoaUInt16 $Bytes ($Base + $DirOffset + 14)
  $count = $named + $ids
  if ($count -le 0 -or $count -gt 512) { return $list }
  for ($i = 0; $i -lt $count; $i++) {
    $entry = $Base + $DirOffset + 16 + ($i * 8)
    $nameOrId = Get-MsoaUInt32 $Bytes $entry
    $target = Get-MsoaUInt32 $Bytes ($entry + 4)
    $list += [pscustomobject]@{
      Id          = ($nameOrId -band 0x7FFFFFFF)
      IsNamed     = (($nameOrId -band 0x80000000) -ne 0)
      IsDirectory = (($target -band 0x80000000) -ne 0)
      Offset      = ($target -band 0x7FFFFFFF)
    }
  }
  return $list
}

# Get-MsoaManifestResource — walk RT_MANIFEST and return the XML plus where it
# sits in the file, so translate can rewrite it in place.
function Get-MsoaManifestResource {
  param([byte[]]$Bytes, $Sections, [uint32]$ResourceRva)
  try {
    $base = ConvertFrom-MsoaRva $Sections $ResourceRva
    if ($base -lt 0) { return $null }
    $types = Get-MsoaResourceEntries $Bytes $base 0
    foreach ($type in $types) {
      if ($type.IsNamed -or $type.Id -ne 24 -or -not $type.IsDirectory) { continue }
      $names = Get-MsoaResourceEntries $Bytes $base $type.Offset
      $chosen = $null
      foreach ($candidate in $names) {
        if (-not $candidate.IsDirectory) { continue }
        if ($candidate.Id -eq 1) { $chosen = $candidate; break }
        if (-not $chosen) { $chosen = $candidate }
      }
      if (-not $chosen) { continue }
      $languages = Get-MsoaResourceEntries $Bytes $base $chosen.Offset
      if ($languages.Count -eq 0) { continue }
      $leaf = $languages[0]
      if ($leaf.IsDirectory) { continue }
      $dataEntry = $base + $leaf.Offset
      $dataRva = Get-MsoaUInt32 $Bytes $dataEntry
      $size = [int](Get-MsoaUInt32 $Bytes ($dataEntry + 4))
      if ($size -le 0 -or $size -gt 4MB) { continue }
      $offset = ConvertFrom-MsoaRva $Sections $dataRva
      if ($offset -lt 0 -or ($offset + $size) -gt $Bytes.Length) { continue }
      $xml = [System.Text.Encoding]::UTF8.GetString($Bytes, $offset, $size)
      $xml = $xml.Trim([char]0, [char]0xfeff).Trim()
      if ($xml -notmatch '<assembly') { continue }
      return [pscustomobject]@{ Xml = $xml; FileOffset = $offset; Size = $size }
    }
  }
  catch {
    return $null
  }
  return $null
}

# ---------------------------------------------------------------------------
# writing
# ---------------------------------------------------------------------------

# Set-MsoaPeHeader — rewrite the OS and subsystem version the file advertises.
# Returns the values before and after, so the report can prove the change.
function Set-MsoaPeHeader {
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [string]$OsVersion = '',
    [string]$SubsystemVersion = ''
  )

  $before = Read-MsoaPeInfo -Path $Path
  if (-not $before.Valid) {
    throw ("not a PE file: {0}" -f $Path)
  }

  $bytes = [System.IO.File]::ReadAllBytes($Path)
  $peOffset = [int](Get-MsoaUInt32 $bytes 0x3c)
  $optional = $peOffset + 24
  $osOffset = 38
  $subsystemOffset = 46
  if ($before.Is64Bit) {
    $osOffset = 40
    $subsystemOffset = 48
  }

  if ($OsVersion) {
    $parts = @((ConvertTo-MsoaVersionParts $OsVersion))
    $maj = [BitConverter]::GetBytes([uint16]$parts[0])
    $min = [BitConverter]::GetBytes([uint16]$parts[1])
    [Array]::Copy($maj, 0, $bytes, $optional + $osOffset, 2)
    [Array]::Copy($min, 0, $bytes, $optional + $osOffset + 2, 2)
  }
  if ($SubsystemVersion) {
    $parts = @((ConvertTo-MsoaVersionParts $SubsystemVersion))
    $maj = [BitConverter]::GetBytes([uint16]$parts[0])
    $min = [BitConverter]::GetBytes([uint16]$parts[1])
    [Array]::Copy($maj, 0, $bytes, $optional + $subsystemOffset, 2)
    [Array]::Copy($min, 0, $bytes, $optional + $subsystemOffset + 2, 2)
  }

  [System.IO.File]::WriteAllBytes($Path, $bytes)
  $checksum = Update-MsoaPeChecksum -Path $Path

  $after = Read-MsoaPeInfo -Path $Path
  return [pscustomobject]@{
    Before          = $before
    After           = $after
    Checksum        = $checksum
    Changed         = (($before.OsVersion -ne $after.OsVersion) -or ($before.SubsystemVersion -ne $after.SubsystemVersion))
  }
}

function ConvertTo-MsoaVersionParts {
  param([string]$Version)
  $parts = @($Version -split '[.]')
  $major = 0
  $minor = 0
  if ($parts.Count -ge 1) { [void][int]::TryParse(($parts[0] -replace '[^0-9].*$', ''), [ref]$major) }
  if ($parts.Count -ge 2) { [void][int]::TryParse(($parts[1] -replace '[^0-9].*$', ''), [ref]$minor) }
  return @($major, $minor)
}

# Update-MsoaPeChecksum — the PE checksum, recomputed after a patch so the file
# is internally consistent. Windows does not enforce it for user executables,
# but a file that claims a stale checksum is a file someone will distrust.
function Update-MsoaPeChecksum {
  param([Parameter(Mandatory = $true)][string]$Path)

  $bytes = [System.IO.File]::ReadAllBytes($Path)
  if ($bytes.Length -lt 64) { return 0 }
  $peOffset = [int](Get-MsoaUInt32 $bytes 0x3c)
  $field = $peOffset + 24 + 64
  if ($field + 4 -gt $bytes.Length) { return 0 }

  $bytes[$field] = 0
  $bytes[$field + 1] = 0
  $bytes[$field + 2] = 0
  $bytes[$field + 3] = 0

  [uint64]$sum = 0
  $length = $bytes.Length
  $i = 0
  while (($i + 1) -lt $length) {
    $sum = $sum + [uint64][BitConverter]::ToUInt16($bytes, $i)
    $sum = ($sum -band 0xFFFFFFFF) + ($sum -shr 32)
    $i += 2
  }
  if ($i -lt $length) {
    $sum = $sum + [uint64]$bytes[$i]
    $sum = ($sum -band 0xFFFFFFFF) + ($sum -shr 32)
  }
  while ($sum -gt 0xFFFF) {
    $sum = ($sum -band 0xFFFF) + ($sum -shr 16)
  }
  $sum = $sum + [uint64]$length
  $checksum = [uint32]($sum -band 0xFFFFFFFF)

  $encoded = [BitConverter]::GetBytes($checksum)
  [Array]::Copy($encoded, 0, $bytes, $field, 4)
  [System.IO.File]::WriteAllBytes($Path, $bytes)
  return $checksum
}

# Set-MsoaManifestInPlace — replace the embedded manifest when the new XML fits
# in the resource the file already reserves. A manifest that grows would mean
# relocating resource data and rebuilding the directory, which MSoA does not do:
# it says so instead of producing a broken file.
function Set-MsoaManifestInPlace {
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [Parameter(Mandatory = $true)][string]$Xml,
    [int]$Offset = -1,
    [int]$Size = 0
  )

  if ($Offset -lt 0 -or $Size -le 0) {
    return [pscustomobject]@{ Ok = $false; Reason = 'no embedded manifest to rewrite' }
  }

  $encoded = [System.Text.Encoding]::UTF8.GetBytes($Xml)
  if ($encoded.Length -gt $Size) {
    return [pscustomobject]@{
      Ok     = $false
      Reason = ('the new manifest needs {0} bytes, the file reserves {1}: a sidecar manifest is not supported for growth' -f $encoded.Length, $Size)
    }
  }

  $bytes = [System.IO.File]::ReadAllBytes($Path)
  if (($Offset + $Size) -gt $bytes.Length) {
    return [pscustomobject]@{ Ok = $false; Reason = 'manifest resource is outside the file' }
  }
  for ($i = 0; $i -lt $Size; $i++) { $bytes[$Offset + $i] = 0x20 }
  [Array]::Copy($encoded, 0, $bytes, $Offset, $encoded.Length)
  [System.IO.File]::WriteAllBytes($Path, $bytes)
  [void](Update-MsoaPeChecksum -Path $Path)
  return [pscustomobject]@{ Ok = $true; Reason = '' }
}
