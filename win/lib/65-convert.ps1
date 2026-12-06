# MSoA for Windows — convert: transport wrappers between archive formats.
#
# convert never patches a gate and never re-signs: it only carries the bytes
# from one container to another, so an artifact built on one OS opens on the
# other. The payload always travels as a zip:
#
#   dir/.app ──┐
#   file ──────┼── payload.zip ──┬── .zip  (the same zip, renamed)
#   .zip ──────┘                 ├── .iso  (ISO9660 with PAYLOAD.ZIP inside)
#   .iso/.dmg ── extract ────────┘── .dmg  (the same ISO bytes, .dmg extension)
#   .exe ── overlay ─────────────┘── .exe  (valid PE32 stub + zip overlay)
#                                └── .app  (the bundle unwrapped from the zip)
#
# A .dmg from here is ISO9660 content with a .dmg extension: hdiutil mounts it
# on a Mac because the contents, not the extension, decide. A .exe from a
# non-Windows host is a minimal valid PE32 stub with the payload appended as a
# zip overlay: any unzip that ignores the prefix, or msoa convert app.exe
# -e zip, recovers it.
#
# No makeappx, no signtool, no administrator — and, unlike translate, no
# Windows required. Everything is syntax PowerShell 2.0 accepts.

$script:MsoaConvertStubB64 = @'
TVoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAQAAAAFBFAABMAQEAAAAAAAAAAAAAAAAA4AAPAQsBCQAAAgAA
ABAAAAAgAAAAEAAAABAAAAAgAAAAAEAAABAAAAACAAAEAAAAAAAAAAQAAAAAAAAA
ADAAAAACAAAAAAAAAgAAAAAAEAAAEAAAAAAQAAAQAAAAAAAAEAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAALnRleHQAAAAAAgAAABAAAAACAAAAAgAA
AAAAAAAAAAAAAAAAIAAAYAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAzwMMAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAA==
'@

function Get-MsoaConvertSlug {
  param([string]$Name = '')
  $slug = $Name.ToLowerInvariant() -replace '[^a-z0-9]+', '-'
  $slug = $slug.Trim([char]'-')
  if (-not $slug) { $slug = 'transport' }
  return $slug
}

function Set-MsoaTextFile {
  param([string]$Path = '', [string]$Text = '')
  $utf8 = New-Object System.Text.UTF8Encoding($false)
  [System.IO.File]::WriteAllText($Path, ($Text -replace "`r`n", "`n"), $utf8)
}

function New-MsoaMacBundle {
  param([string]$Final = '', [string]$Base = '', [string]$PayloadZip = '')
  $name = $Base -replace '["\\$`]', ''
  if (-not $name) { $name = 'MSoA Transport' }
  $slug = Get-MsoaConvertSlug $Base
  $xml = $name.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;')
  if (Test-Path -LiteralPath $Final) { Remove-Item -LiteralPath $Final -Recurse -Force }
  $contents = Join-Path $Final 'Contents'
  $macos = Join-Path $contents 'MacOS'
  $resources = Join-Path $contents 'Resources'
  New-Item -ItemType Directory -Path $macos -Force | Out-Null
  New-Item -ItemType Directory -Path $resources -Force | Out-Null

  $plist = @'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleDisplayName</key>
	<string>@@NAME@@</string>
	<key>CFBundleExecutable</key>
	<string>launcher</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>local.msoa.transport.@@SLUG@@</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>@@NAME@@</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0</string>
	<key>CFBundleSignature</key>
	<string>????</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSApplicationCategoryType</key>
	<string>public.app-category.utilities</string>
	<key>LSMinimumSystemVersion</key>
	<string>10.13</string>
	<key>NSHighResolutionCapable</key>
	<true/>
</dict>
</plist>
'@
  Set-MsoaTextFile -Path (Join-Path $contents 'Info.plist') -Text $plist.Replace('@@NAME@@', $xml).Replace('@@SLUG@@', $slug)
  [System.IO.File]::WriteAllBytes((Join-Path $contents 'PkgInfo'), [System.Text.Encoding]::ASCII.GetBytes('APPL????'))

  $launcher = @'
#!/bin/bash
# MSoA transport launcher: opens the payload this bundle carries.
set -u
name="@@NAME@@"
resources="$(cd "$(dirname "$0")/../Resources" 2>/dev/null && pwd)"
payload="$resources/Payload.zip"
support="$HOME/Library/Application Support/MSoA/Wrappers/@@SLUG@@"

alert() {
  /usr/bin/osascript -e "display alert \"$name\" message \"$1\" as warning" >/dev/null 2>&1 || true
}

[ -f "$payload" ] || { alert "This app carries no payload."; exit 1; }

if [ ! -f "$support/.ready" ] || [ "$payload" -nt "$support/.ready" ]; then
  rm -rf "$support"
  mkdir -p "$support" || { alert "Cannot create $support"; exit 1; }
  /usr/bin/ditto -x -k "$payload" "$support" >/dev/null 2>&1 \
    || { alert "Cannot expand the payload."; exit 1; }
  /usr/bin/xattr -dr com.apple.quarantine "$support" >/dev/null 2>&1 || true
  /usr/bin/touch "$support/.ready"
fi

bundle="$(/usr/bin/find "$support" -maxdepth 3 -type d -name '*.app' 2>/dev/null | /usr/bin/head -n 1)"
if [ -n "$bundle" ]; then
  /usr/bin/xattr -dr com.apple.quarantine "$bundle" >/dev/null 2>&1 || true
  exec /usr/bin/open "$bundle"
fi

image="$(/usr/bin/find "$support" -maxdepth 2 -type f \( -name '*.dmg' -o -name '*.iso' \) 2>/dev/null | /usr/bin/head -n 1)"
if [ -n "$image" ]; then exec /usr/bin/open "$image"; fi

windows="$(/usr/bin/find "$support" -maxdepth 3 -type f -name '*.exe' 2>/dev/null | /usr/bin/head -n 1)"
if [ -n "$windows" ]; then
  alert "This payload is a Windows program. Open it on Windows, or carry it back with msoa convert."
  /usr/bin/open -R "$windows"
  exit 0
fi

first="$(/usr/bin/find "$support" -mindepth 1 -maxdepth 1 2>/dev/null | /usr/bin/head -n 1)"
if [ -n "$first" ]; then exec /usr/bin/open "$first"; fi
alert "This payload is empty."
exit 1
'@
  $launcherPath = Join-Path $macos 'launcher'
  Set-MsoaTextFile -Path $launcherPath -Text $launcher.Replace('@@NAME@@', $name).Replace('@@SLUG@@', $slug)

  if ($script:MsoaDataDir) {
    $icon = Join-Path $script:MsoaDataDir 'AppIcon.icns'
    if (Test-Path -LiteralPath $icon -PathType Leaf) {
      Copy-MsoaFile -From $icon -To (Join-Path $resources 'AppIcon.icns')
    }
    else { Write-MsoaNote 'no icon to copy (data/AppIcon.icns is missing); the bundle still works' }
  }
  Copy-MsoaFile -From $PayloadZip -To (Join-Path $resources 'Payload.zip')
  $readme = @('
' + $name + ' — carried by MSoA convert.', '',
    'This is a native macOS app bundle around a payload built for another system.',
    'Double-click it: it expands Payload.zip into',
    ('  ~/Library/Application Support/MSoA/Wrappers/' + $slug),
    'and opens what it finds there with Launch Services.', '',
    'Transport only: MSoA did not patch, lower or sign the payload.') -join "`n"
  Set-MsoaTextFile -Path (Join-Path $resources 'README.txt') -Text $readme
  return $true
}

function Get-MsoaConvertSingleExe {
  param([string]$ZipPath = '', [string]$TempDir = '')
  if (Test-Path -LiteralPath $TempDir) { Remove-Item -LiteralPath $TempDir -Recurse -Force }
  New-Item -ItemType Directory -Path $TempDir -Force | Out-Null
  try { Expand-MsoaArchiveFile -Path $ZipPath -Destination $TempDir }
  catch { return $null }
  $top = @(Get-ChildItem -LiteralPath $TempDir -Force)
  if ($top.Count -ne 1) { return $null }
  if ($top[0].PSIsContainer) { return $null }
  if (-not $top[0].Name.ToLowerInvariant().EndsWith('.exe')) { return $null }
  return $top[0].FullName
}

function Get-MsoaConvertExtension {
  param([string]$Name = '')
  $ext = $Name
  if ($ext -match '^\.(.+)$') { $ext = $Matches[1] }
  return $ext.ToLowerInvariant()
}

function Get-MsoaConvertBase {
  param([string]$Path = '')
  $base = [System.IO.Path]::GetFileName($Path)
  if (-not $base) { return 'msoa-convert' }
  foreach ($candidate in @('.app', '.zip', '.iso', '.dmg', '.exe', '.msix', '.appx')) {
    if ($base.ToLowerInvariant().EndsWith($candidate)) {
      $base = $base.Substring(0, $base.Length - $candidate.Length)
      break
    }
  }
  $base = ($base -replace ':', '')
  if (-not $base) { $base = 'msoa-convert' }
  return $base
}

function Test-MsoaIsoImage {
  param([string]$Path = '')
  try {
    $stream = [System.IO.File]::OpenRead($Path)
    try {
      if ($stream.Length -lt (21 * 2048)) { return $false }
      $stream.Seek(16 * 2048, [System.IO.SeekOrigin]::Begin) | Out-Null
      $buffer = New-Object byte[] 6
      $read = $stream.Read($buffer, 0, 6)
      if ($read -ne 6) { return $false }
      if ($buffer[0] -ne 1) { return $false }
      return ([System.Text.Encoding]::ASCII.GetString($buffer, 1, 5) -eq 'CD001')
    }
    finally { $stream.Dispose() }
  }
  catch { return $false }
}

function Get-MsoaBoth16 {
  param([int]$Value = 0)
  $le = [System.BitConverter]::GetBytes([System.UInt16]$Value)
  $be = [byte[]]@($le[1], $le[0])
  $out = New-Object byte[] 4
  [System.Array]::Copy($le, 0, $out, 0, 2)
  [System.Array]::Copy($be, 0, $out, 2, 2)
  return $out
}

function Get-MsoaBoth32 {
  param([int]$Value = 0)
  $le = [System.BitConverter]::GetBytes([System.UInt32]$Value)
  $be = [byte[]]@($le[3], $le[2], $le[1], $le[0])
  $out = New-Object byte[] 8
  [System.Array]::Copy($le, 0, $out, 0, 4)
  [System.Array]::Copy($be, 0, $out, 4, 4)
  return $out
}

function Get-MsoaIsoDirRecord {
  param([int]$Extent = 0, [int]$Size = 0, [int]$Flags = 0, [byte[]]$Ident = $null)
  $idlen = $Ident.Length
  $length = 33 + $idlen
  if (($idlen % 2) -eq 0) { $length++ }
  $rec = New-Object byte[] $length
  $rec[0] = [byte]$length
  $rec[1] = 0
  $both = Get-MsoaBoth32 $Extent
  [System.Array]::Copy($both, 0, $rec, 2, 8)
  $both = Get-MsoaBoth32 $Size
  [System.Array]::Copy($both, 0, $rec, 10, 8)
  $rec[18] = 125; $rec[19] = 1; $rec[20] = 1
  $rec[21] = 12; $rec[22] = 0; $rec[23] = 0; $rec[24] = 0
  $rec[25] = [byte]$Flags
  $rec[26] = 0; $rec[27] = 0
  $both = Get-MsoaBoth16 1
  [System.Array]::Copy($both, 0, $rec, 28, 4)
  $rec[32] = [byte]$idlen
  [System.Array]::Copy($Ident, 0, $rec, 33, $idlen)
  return $rec
}

function New-MsoaIsoImage {
  param([string]$PayloadZip = '', [string]$OutPath = '', [string]$VolId = 'MSOA')
  $Sector = 2048
  $vol = 'MSOA'
  if ($VolId) { $vol = $VolId.ToUpperInvariant() -replace '[^A-Z0-9_]', '_' }
  if ($vol.Length -gt 32) { $vol = $vol.Substring(0, 32) }
  if (-not $vol) { $vol = 'MSOA' }
  $payload = [System.IO.File]::ReadAllBytes($PayloadZip)
  $readmeText = "Created by MSoA convert.`r`nThis image is a transport wrapper: it carries PAYLOAD.ZIP.`r`nOn macOS, mount it and expand PAYLOAD.ZIP, or run:`r`n  msoa convert image.iso -e zip`r`n"
  $readme = [System.Text.Encoding]::ASCII.GetBytes($readmeText)
  $names = @('PAYLOAD.ZIP', 'README.TXT')
  $datas = @($payload, $readme)
  $rootSector = 20
  $dataStart = 21
  $extents = @(0, 0)
  $current = $dataStart
  for ($i = 0; $i -lt $datas.Count; $i++) {
    $extents[$i] = $current
    $sectors = [Math]::Max(1, [int][Math]::Ceiling($datas[$i].Length / $Sector))
    $current += $sectors
  }
  $volSpace = $current
  $image = New-Object byte[] ($volSpace * $Sector)

  $pvd = New-Object byte[] $Sector
  $pvd[0] = 1
  $ascii = [System.Text.Encoding]::ASCII.GetBytes('CD001')
  [System.Array]::Copy($ascii, 0, $pvd, 1, 5)
  $pvd[6] = 1
  for ($i = 8; $i -lt 40; $i++) { $pvd[$i] = 32 }
  $vidBytes = [System.Text.Encoding]::ASCII.GetBytes($vol)
  [System.Array]::Copy($vidBytes, 0, $pvd, 40, $vidBytes.Length)
  for ($i = 40 + $vidBytes.Length; $i -lt 72; $i++) { $pvd[$i] = 32 }
  $both = Get-MsoaBoth32 $volSpace
  [System.Array]::Copy($both, 0, $pvd, 80, 8)
  $both = Get-MsoaBoth16 1
  [System.Array]::Copy($both, 0, $pvd, 120, 4)
  [System.Array]::Copy($both, 0, $pvd, 124, 4)
  $both = Get-MsoaBoth16 $Sector
  [System.Array]::Copy($both, 0, $pvd, 128, 4)
  $both = Get-MsoaBoth32 10
  [System.Array]::Copy($both, 0, $pvd, 132, 8)
  $le = [System.BitConverter]::GetBytes([System.UInt32]18)
  [System.Array]::Copy($le, 0, $pvd, 140, 4)
  $be = [byte[]]@($le[3], $le[2], $le[1], $le[0])
  [System.Array]::Copy($be, 0, $pvd, 148, 4)
  $rootRec = Get-MsoaIsoDirRecord -Extent $rootSector -Size $Sector -Flags 2 -Ident ([byte[]]@(0))
  [System.Array]::Copy($rootRec, 0, $pvd, 156, $rootRec.Length)
  foreach ($span in @(@(190, 318), @(318, 446), @(446, 574), @(574, 702))) {
    for ($i = $span[0]; $i -lt $span[1]; $i++) {
      if ($pvd[$i] -eq 0) { $pvd[$i] = 32 }
    }
  }
  [System.Array]::Copy($pvd, 0, $image, 16 * $Sector, $Sector)

  $term = New-Object byte[] $Sector
  $term[0] = 255
  [System.Array]::Copy($ascii, 0, $term, 1, 5)
  $term[6] = 1
  [System.Array]::Copy($term, 0, $image, 17 * $Sector, $Sector)

  $leTable = New-Object byte[] $Sector
  $leTable[0] = 1
  $leBytes = [System.BitConverter]::GetBytes([System.UInt32]$rootSector)
  [System.Array]::Copy($leBytes, 0, $leTable, 2, 4)
  $leParent = [System.BitConverter]::GetBytes([System.UInt16]1)
  [System.Array]::Copy($leParent, 0, $leTable, 6, 2)
  [System.Array]::Copy($leTable, 0, $image, 18 * $Sector, $Sector)

  $beTable = New-Object byte[] $Sector
  $beTable[0] = 1
  $beBytes = [byte[]]@($leBytes[3], $leBytes[2], $leBytes[1], $leBytes[0])
  [System.Array]::Copy($beBytes, 0, $beTable, 2, 4)
  $beTable[6] = 0; $beTable[7] = 1
  [System.Array]::Copy($beTable, 0, $image, 19 * $Sector, $Sector)

  $root = New-Object byte[] $Sector
  $pos = 0
  foreach ($pair in @(@([byte[]]@(0), 2), @([byte[]]@(1), 2))) {
    $record = Get-MsoaIsoDirRecord -Extent $rootSector -Size $Sector -Flags $pair[1] -Ident $pair[0]
    [System.Array]::Copy($record, 0, $root, $pos, $record.Length)
    $pos += $record.Length
  }
  for ($i = 0; $i -lt $names.Count; $i++) {
    $idBytes = [System.Text.Encoding]::ASCII.GetBytes($names[$i] + ';1')
    $record = Get-MsoaIsoDirRecord -Extent $extents[$i] -Size $datas[$i].Length -Flags 0 -Ident $idBytes
    [System.Array]::Copy($record, 0, $root, $pos, $record.Length)
    $pos += $record.Length
  }
  [System.Array]::Copy($root, 0, $image, 20 * $Sector, $Sector)
  for ($i = 0; $i -lt $datas.Count; $i++) {
    [System.Array]::Copy($datas[$i], 0, $image, $extents[$i] * $Sector, $datas[$i].Length)
  }
  $parent = Split-Path -Parent $OutPath
  if ($parent -and -not (Test-Path -LiteralPath $parent)) {
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
  }
  [System.IO.File]::WriteAllBytes($OutPath, $image)
}

function Expand-MsoaIsoImage {
  param([string]$Path = '', [string]$Destination = '')
  if (-not (Test-Path -LiteralPath $Destination)) {
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
  }
  $Sector = 2048
  $image = [System.IO.File]::ReadAllBytes($Path)
  if ($image.Length -lt (21 * $Sector)) { Stop-Msoa ("not an ISO9660 image: {0}" -f $Path) }
  if ([System.Text.Encoding]::ASCII.GetString($image, 16 * $Sector + 1, 5) -ne 'CD001') {
    Stop-Msoa ("not an ISO9660 image: {0}" -f $Path)
  }
  $rootExtent = [System.BitConverter]::ToUInt32($image, 16 * $Sector + 156 + 2)
  $rootSize = [System.BitConverter]::ToUInt32($image, 16 * $Sector + 156 + 10)
  $written = New-Object System.Collections.ArrayList
  $pos = 0
  while ($pos -lt $rootSize) {
    $base = [int]$rootExtent * $Sector + $pos
    $length = [int]$image[$base]
    if ($length -eq 0) {
      $next = (([int]($pos / $Sector) + 1) * $Sector)
      if ($next -le $pos -or $next -ge $rootSize) { break }
      $pos = $next
      continue
    }
    $flags = [int]$image[$base + 25]
    $idlen = [int]$image[$base + 32]
    $ident = [System.Text.Encoding]::ASCII.GetString($image, $base + 33, $idlen)
    $extent = [System.BitConverter]::ToUInt32($image, $base + 2)
    $size = [System.BitConverter]::ToUInt32($image, $base + 10)
    $isDot = ($ident -eq [char]0) -or ($ident -eq [char]1)
    if ((-not $isDot) -and ($flags -ne 2)) {
      $name = $ident -replace ';1$', ''
      $name = ($name -replace '[^A-Za-z0-9_.]', '_')
      $dest = Join-Path $Destination $name
      $data = New-Object byte[] $size
      [System.Array]::Copy($image, [int]$extent * $Sector, $data, 0, $size)
      [System.IO.File]::WriteAllBytes($dest, $data)
      [void]$written.Add($dest)
    }
    $pos += $length
  }
  return @($written)
}

function Find-MsoaExeOverlay {
  param([string]$Path = '', [string]$OutZip = '')
  $data = [System.IO.File]::ReadAllBytes($Path)
  $at = -1
  for ($i = 0; $i -lt ($data.Length - 4); $i++) {
    if ($data[$i] -eq 80 -and $data[$i + 1] -eq 75 -and $data[$i + 2] -eq 3 -and $data[$i + 3] -eq 4) {
      $at = $i
      break
    }
  }
  if ($at -lt 0) { return -1 }
  $size = $data.Length - $at
  $overlay = New-Object byte[] $size
  [System.Array]::Copy($data, $at, $overlay, 0, $size)
  [System.IO.File]::WriteAllBytes($OutZip, $overlay)
  return $at
}

function New-MsoaConvertArchive {
  param([string]$Source = '', [string]$ZipPath = '', [switch]$KeepParent)
  $parent = Split-Path -Parent $ZipPath
  if ($parent -and -not (Test-Path -LiteralPath $parent)) {
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
  }
  if (Test-Path -LiteralPath $ZipPath) { Remove-Item -LiteralPath $ZipPath -Force }
  $backend = Get-MsoaArchiveBackend
  if ($backend -eq 'zipfile') {
    # .NET Framework keeps ZipArchiveMode in System.IO.Compression, apart from the
    # FileSystem assembly: load both, or Windows PowerShell 5.1 cannot name it.
    try { Add-Type -AssemblyName 'System.IO.Compression' -ErrorAction Stop }
    catch { }
    try { Add-Type -AssemblyName 'System.IO.Compression.FileSystem' -ErrorAction Stop }
    catch { }
    $archive = [System.IO.Compression.ZipFile]::Open($ZipPath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
      if ((Test-Path -LiteralPath $Source -PathType Container) -and $KeepParent) {
        $root = Split-Path -Parent $Source
        if (-not $root) { $root = (Get-Location).Path }
        $files = @(Get-ChildItem -LiteralPath $Source -Recurse -Force | Where-Object { -not $_.PSIsContainer })
        foreach ($file in $files) {
          $relative = $file.FullName.Substring($root.TrimEnd('\', '/').Length + 1) -replace '\\', '/'
          [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, $relative, [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
        }
      }
      elseif (Test-Path -LiteralPath $Source -PathType Container) {
        $files = @(Get-ChildItem -LiteralPath $Source -Recurse -Force | Where-Object { -not $_.PSIsContainer })
        foreach ($file in $files) {
          $relative = $file.FullName.Substring($Source.TrimEnd('\', '/').Length + 1) -replace '\\', '/'
          [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, $relative, [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
        }
      }
      else {
        $name = [System.IO.Path]::GetFileName($Source)
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $Source, $name, [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
      }
    }
    finally { $archive.Dispose() }
    return
  }
  if ($backend -eq 'shell') {
    $header = New-Object byte[] 22
    $header[0] = 80; $header[1] = 75; $header[2] = 5; $header[3] = 6
    [System.IO.File]::WriteAllBytes($ZipPath, $header)
    $shell = New-Object -ComObject Shell.Application
    try {
      $zipFolder = $shell.NameSpace($ZipPath)
      if (-not $zipFolder) { Stop-Msoa ("cannot write {0} as a zip archive" -f $ZipPath) }
      $zipFolder.CopyHere($Source, 532)
      $deadline = (Get-Date).AddSeconds(120)
      while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 500
        try {
          if (@($zipFolder.Items()).Count -gt 0) { break }
        }
        catch { }
      }
    }
    finally {
      try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell) } catch { }
    }
    return
  }
  Stop-Msoa 'cannot write a zip here: no zip support (.NET 4.5 has System.IO.Compression, Windows XP/Explorer has its own; a non-Windows host has neither)'
}

function Get-MsoaConvertPayload {
  param([string]$SourcePath = '', [string]$TempDir = '')
  $payload = Join-Path $TempDir 'payload.zip'
  if (Test-Path -LiteralPath $SourcePath -PathType Container) {
    New-MsoaConvertArchive -Source $SourcePath -ZipPath $payload -KeepParent
    return $payload
  }
  if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf)) {
    Stop-Msoa ("no such file or directory: {0}" -f $SourcePath)
  }
  $lower = $SourcePath.ToLowerInvariant()
  if ($lower.EndsWith('.zip')) {
    Copy-MsoaFile -From $SourcePath -To $payload
    return $payload
  }
  if ($lower.EndsWith('.iso') -or $lower.EndsWith('.dmg')) {
    if (Test-MsoaIsoImage -Path $SourcePath) {
      $isoDir = Join-Path $TempDir 'iso'
      New-Item -ItemType Directory -Path $isoDir -Force | Out-Null
      $files = @(Expand-MsoaIsoImage -Path $SourcePath -Destination $isoDir)
      $inner = Join-Path $isoDir 'PAYLOAD.ZIP'
      if (Test-Path -LiteralPath $inner -PathType Leaf) {
        Copy-MsoaFile -From $inner -To $payload
      }
      else {
        New-MsoaConvertArchive -Source $isoDir -ZipPath $payload
      }
      return $payload
    }
    Write-MsoaNote ("not an ISO9660 image: carrying {0} as a single file" -f [System.IO.Path]::GetFileName($SourcePath))
    $single = Join-Path $TempDir 'single'
    New-Item -ItemType Directory -Path $single -Force | Out-Null
    Copy-MsoaFile -From $SourcePath -To (Join-Path $single ([System.IO.Path]::GetFileName($SourcePath)))
    New-MsoaConvertArchive -Source (Join-Path $single ([System.IO.Path]::GetFileName($SourcePath))) -ZipPath $payload
    return $payload
  }
  if ($lower.EndsWith('.exe')) {
    $at = Find-MsoaExeOverlay -Path $SourcePath -OutZip $payload
    if ($at -ge 0) {
      Write-MsoaNote ("found the zip overlay inside {0}" -f [System.IO.Path]::GetFileName($SourcePath))
      return $payload
    }
    $single = Join-Path $TempDir 'single'
    New-Item -ItemType Directory -Path $single -Force | Out-Null
    Copy-MsoaFile -From $SourcePath -To (Join-Path $single ([System.IO.Path]::GetFileName($SourcePath)))
    New-MsoaConvertArchive -Source (Join-Path $single ([System.IO.Path]::GetFileName($SourcePath))) -ZipPath $payload
    return $payload
  }
  $probe = New-Object byte[] 4
  try {
    $stream = [System.IO.File]::OpenRead($SourcePath)
    try { [void]$stream.Read($probe, 0, 4) }
    finally { $stream.Dispose() }
  }
  catch { }
  if ($probe[0] -eq 80 -and $probe[1] -eq 75) {
    Copy-MsoaFile -From $SourcePath -To $payload
    return $payload
  }
  $single = Join-Path $TempDir 'single'
  New-Item -ItemType Directory -Path $single -Force | Out-Null
  Copy-MsoaFile -From $SourcePath -To (Join-Path $single ([System.IO.Path]::GetFileName($SourcePath)))
  New-MsoaConvertArchive -Source (Join-Path $single ([System.IO.Path]::GetFileName($SourcePath))) -ZipPath $payload
  return $payload
}

function Invoke-MsoaConvert {
  param([string[]]$Arguments = @())

  $parsed = Get-MsoaParseOptions -Arguments $Arguments -ValueOptions @(
    '--to', '-e', '--ext', '--format', '--output', '-o'
  ) -FlagOptions @('--force', '-f', '--dry-run', '-n')
  if ($parsed.Positional.Count -eq 0) {
    Stop-Msoa 'usage: msoa convert <input> -e <zip|iso|dmg|exe|app> [--output DIR]'
  }
  if ($parsed.Positional.Count -gt 1) {
    Stop-Msoa 'convert takes one input at a time'
  }
  $source = $parsed.Positional[0]
  $options = $parsed.Options
  $ext = Get-MsoaOption $options '--to'
  if (-not $ext) { $ext = Get-MsoaOption $options '-e' }
  if (-not $ext) { $ext = Get-MsoaOption $options '--ext' }
  if (-not $ext) { $ext = Get-MsoaOption $options '--format' }
  if (-not $ext) { Stop-Msoa 'convert needs -e <zip|iso|dmg|exe|app> (e.g. msoa convert MyApp.app -e dmg)' }
  $ext = Get-MsoaConvertExtension $ext
  if (@('zip', 'iso', 'dmg', 'exe', 'app') -notcontains $ext) {
    Stop-Msoa ("convert: unsupported format '{0}' (use: zip, iso, dmg, exe, app)" -f $ext)
  }
  $outputRoot = Get-MsoaOption $options '--output'
  if (-not $outputRoot) { $outputRoot = Get-MsoaOption $options '-o' }
  if (-not $outputRoot) { $outputRoot = $script:MsoaDefaultOutput }
  $outputRoot = Resolve-MsoaPath $outputRoot
  $dryRun = Test-MsoaOption $options '--dry-run'
  if (-not $dryRun) { $dryRun = Test-MsoaOption $options '-n' }
  $force = Test-MsoaOption $options '--force'
  if (-not $force) { $force = Test-MsoaOption $options '-f' }
  $base = Get-MsoaConvertBase $source
  $final = Join-Path $outputRoot ($base + '.' + $ext)
  if ($ext -eq 'app') { $final = Join-Path $outputRoot ($base + '.app') }

  Start-MsoaReport $source
  Write-MsoaHeading 'MSoA convert'
  Write-MsoaField 'input' $source
  Write-MsoaField 'format' $ext
  Write-MsoaField 'output' $final
  Write-MsoaNote 'transport only: bytes are carried over, nothing is patched or signed'

  if ($dryRun) {
    Write-MsoaLine ''
    Write-MsoaNote 'dry run: nothing was written'
    Write-MsoaNote ("would carry {0} to a .{1} wrapper" -f [System.IO.Path]::GetFileName($source), $ext)
    return 0
  }

  if ((Test-Path -LiteralPath $final) -and -not $force) {
    Complete-MsoaReport 'failed: output exists'
    Stop-Msoa ("already exists: {0} (use --force to replace it)" -f $final)
  }

  $tempDir = New-MsoaTempDir
  try {
    Write-MsoaStep 'carrying the payload'
    $payload = Get-MsoaConvertPayload -SourcePath $source -TempDir $tempDir
    $size = (Get-Item -LiteralPath $payload).Length
    Write-MsoaOk ('payload zipped ({0} bytes)' -f $size)

    Write-MsoaStep ('writing the .' + $ext + ' wrapper')
    if (-not (Test-Path -LiteralPath $outputRoot)) {
      New-Item -ItemType Directory -Path $outputRoot -Force | Out-Null
    }
    if (Test-Path -LiteralPath $final) {
      Remove-Item -LiteralPath $final -Recurse -Force
    }

    if ($ext -eq 'zip') {
      Copy-MsoaFile -From $payload -To $final
    }
    elseif ($ext -eq 'iso' -or $ext -eq 'dmg') {
      $vol = ($base.ToUpperInvariant() -replace '[^A-Z0-9_]', '_')
      if ($vol.Length -gt 16) { $vol = $vol.Substring(0, 16) }
      if (-not $vol) { $vol = 'MSOA' }
      New-MsoaIsoImage -PayloadZip $payload -OutPath $final -VolId $vol
      if ($ext -eq 'dmg') {
        Write-MsoaNote 'a .dmg from here is ISO9660 content with a .dmg extension: it mounts on a Mac'
      }
    }
    elseif ($ext -eq 'exe') {
      $carried = Get-MsoaConvertSingleExe -ZipPath $payload -TempDir (Join-Path $tempDir 'exe')
      if ($carried) {
        Copy-MsoaFile -From $carried -To $final
        Write-MsoaOk 'the payload already is a Windows executable: carried unchanged'
        Write-MsoaNote 'it runs natively on Windows, with no stub in front of it'
      }
      else {
        $stub = [Convert]::FromBase64String($script:MsoaConvertStubB64)
        $zipBytes = [System.IO.File]::ReadAllBytes($payload)
        $out = New-Object byte[] ($stub.Length + $zipBytes.Length)
        [System.Array]::Copy($stub, 0, $out, 0, $stub.Length)
        [System.Array]::Copy($zipBytes, 0, $out, $stub.Length, $zipBytes.Length)
        [System.IO.File]::WriteAllBytes($final, $out)
        Write-MsoaNote 'a .exe from here is a valid PE32 stub with the payload as overlay: unzip it or run msoa convert app.exe -e zip'
      }
    }
    elseif ($ext -eq 'app') {
      $unzip = Join-Path $tempDir 'unzip'
      New-Item -ItemType Directory -Path $unzip -Force | Out-Null
      Expand-MsoaArchiveFile -Path $payload -Destination $unzip
      $found = @(Get-ChildItem -LiteralPath $unzip -Filter '*.app' | Where-Object { $_.PSIsContainer })
      if ($found.Count -eq 1 -and (Test-Path -LiteralPath (Join-Path $found[0].FullName 'Contents'))) {
        Copy-Item -Path $found[0].FullName -Destination $final -Recurse -Force
      }
      else {
        $nested = @(Get-ChildItem -LiteralPath $unzip -Recurse -Force | Where-Object { $_.PSIsContainer -and $_.Name.ToLowerInvariant().EndsWith('.app') } | Select-Object -First 1)
        if ($nested -and (Test-Path -LiteralPath (Join-Path $nested.FullName 'Contents'))) {
          Copy-Item -Path $nested.FullName -Destination $final -Recurse -Force
        }
        else {
          $staging = $final + '.tmp'
          if (New-MsoaMacBundle -Final $staging -Base $base -PayloadZip $payload) {
            Move-Item -LiteralPath $staging -Destination $final -Force
            Write-MsoaOk 'built a native macOS bundle around the payload'
            Write-MsoaNote 'Finder shows an icon; double-click expands the payload and opens it'
            Write-MsoaNote 'built on Windows: run chmod +x Contents/MacOS/launcher if the copy loses its executable bit'
          }
          else {
            if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
            Complete-MsoaReport 'failed: could not build the bundle'
            Stop-Msoa ("could not build a macOS bundle for {0}" -f [System.IO.Path]::GetFileName($source))
          }
        }
      }
    }
  }
  catch {
    Complete-MsoaReport 'failed'
    throw $_.Exception.Message
  }

  if ($ext -eq 'app') {
    if (-not (Test-Path -LiteralPath $final -PathType Container)) {
      Complete-MsoaReport 'failed'
      Stop-Msoa ("could not write {0}" -f $final)
    }
  }
  else {
    if (-not (Test-Path -LiteralPath $final -PathType Leaf)) {
      Complete-MsoaReport 'failed'
      Stop-Msoa ("could not write {0}" -f $final)
    }
  }

  Complete-MsoaReport 'converted'
  Write-MsoaHeading 'Result'
  Write-MsoaField 'converted' $final
  Write-MsoaField 'format' $ext
  if ($script:MsoaLastReport) { Write-MsoaField 'report' $script:MsoaLastReport }
  Write-MsoaLine ''
  Write-MsoaLine ('  Back again with:  msoa convert "{0}" -e zip' -f $final)
  return 0
}
