# MSoA for Windows — fixtures for the test suite.
#
# A real Windows machine has real .exe files; a Linux CI runner does not. These
# builders write small, valid files with the parts MSoA reads: a PE header, an
# RT_MANIFEST resource, an import table, and an MSIX package. They exist so the
# same assertions run on every platform, and the Windows job still checks real
# system binaries on top.

function Set-TestUInt16 {
  param([byte[]]$Bytes, [int]$Offset, [int]$Value)
  $Bytes[$Offset] = [byte]($Value -band 0xFF)
  $Bytes[$Offset + 1] = [byte](($Value -shr 8) -band 0xFF)
}

function Set-TestUInt32 {
  param([byte[]]$Bytes, [int]$Offset, [int]$Value)
  $Bytes[$Offset] = [byte]($Value -band 0xFF)
  $Bytes[$Offset + 1] = [byte](($Value -shr 8) -band 0xFF)
  $Bytes[$Offset + 2] = [byte](($Value -shr 16) -band 0xFF)
  $Bytes[$Offset + 3] = [byte](($Value -shr 24) -band 0xFF)
}

function Set-TestAscii {
  param([byte[]]$Bytes, [int]$Offset, [string]$Text)
  for ($i = 0; $i -lt $Text.Length; $i++) {
    $Bytes[$Offset + $i] = [byte][char]$Text[$i]
  }
}

# New-TestResourceBlob <manifest> <resource rva> — an RT_MANIFEST tree.
function New-TestResourceBlob {
  param([string]$Manifest = '', [int]$ResourceRva = 0x2000)

  $manifestBytes = [System.Text.Encoding]::UTF8.GetBytes($Manifest)
  # root 0x18, type dir 0x18, name dir 0x30, data entry 0x48, manifest 0x58
  $blob = New-Object 'byte[]' (0x58 + $manifestBytes.Length)
  for ($i = 0; $i -lt $blob.Length; $i++) { $blob[$i] = 0 }

  # root: one id entry
  Set-TestUInt16 $blob 0x0c 0
  Set-TestUInt16 $blob 0x0e 1
  Set-TestUInt32 $blob 0x10 24           # type RT_MANIFEST
  Set-TestUInt32 $blob 0x14 0x80000018   # subdirectory at 0x18

  # type directory at 0x18: one id entry (1 = the application manifest)
  Set-TestUInt16 $blob 0x24 0     # named entries
  Set-TestUInt16 $blob 0x26 1     # id entries
  Set-TestUInt32 $blob 0x28 1
  Set-TestUInt32 $blob 0x2c 0x80000030

  # name directory at 0x30: one language entry, 0x409
  Set-TestUInt16 $blob 0x3c 0     # named entries
  Set-TestUInt16 $blob 0x3e 1     # id entries
  Set-TestUInt32 $blob 0x40 0x0409
  Set-TestUInt32 $blob 0x44 0x48

  # data entry: rva, size
  Set-TestUInt32 $blob 0x48 ($ResourceRva + 0x58)
  Set-TestUInt32 $blob 0x4c $manifestBytes.Length
  [Array]::Copy($manifestBytes, 0, $blob, 0x58, $manifestBytes.Length)
  return $blob
}

# New-TestPeFile <path> — a PE image with an optional manifest and imports.
function New-TestPeFile {
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [string]$Machine = 'x64',
    [string]$OsVersion = '6.1',
    [string]$SubsystemVersion = '6.1',
    [string]$Subsystem = 'console',
    [string]$Manifest = '',
    [string[]]$Imports = @('KERNEL32.dll'),
    [hashtable]$ImportFunctions = @{}
  )

  $is64 = ($Machine -ne 'x86')
  $machineValue = 0x8664
  if ($Machine -eq 'x86') { $machineValue = 0x014c }
  if ($Machine -eq 'arm64') { $machineValue = 0xaa64 }
  $subsystemValue = 3
  if ($Subsystem -eq 'gui') { $subsystemValue = 2 }

  $optionalSize = 240
  if (-not $is64) { $optionalSize = 224 }

  $peOffset = 0x80
  $coffOffset = $peOffset + 4
  $optionalOffset = $coffOffset + 20
  $sectionTable = $optionalOffset + $optionalSize
  $sectionCount = 1
  if ($Manifest) { $sectionCount = 2 }
  $rawStart = 0x200
  if (($sectionTable + ($sectionCount * 40)) -gt $rawStart) {
    throw 'the fixture header does not fit before the first section'
  }

  # .text: one import descriptor per DLL, then a terminator, then the DLL names,
  # then one import lookup table per DLL and the IMAGE_IMPORT_BY_NAME entries it
  # points at. The lookup tables are only built for the DLLs the caller lists
  # functions for, which is what the shim and its tests need.
  $textRva = 0x1000
  $descriptorSize = ($Imports.Count + 1) * 20

  $nameOffsets = @()
  $cursor = $descriptorSize
  foreach ($name in $Imports) {
    $nameOffsets += $cursor
    $cursor = $cursor + $name.Length + 1
  }

  $functionsByDll = @()
  foreach ($name in $Imports) {
    $list = @()
    if ($ImportFunctions -and $ImportFunctions.ContainsKey($name)) {
      $list = @($ImportFunctions[$name])
    }
    $functionsByDll += , $list
  }

  $width = 4
  if ($is64) { $width = 8 }

  $iltBase = $cursor
  while (($iltBase % 8) -ne 0) { $iltBase++ }
  $iltOffsets = @()
  $iltSize = 0
  foreach ($list in $functionsByDll) {
    if ($list.Count -gt 0) {
      $iltOffsets += ($iltBase + $iltSize)
      $iltSize = $iltSize + (($list.Count + 1) * $width)
    }
    else {
      $iltOffsets += 0
    }
  }

  $blobBase = $iltBase + $iltSize
  $blobOffsets = @{}
  $cursor = 0
  for ($index = 0; $index -lt $functionsByDll.Count; $index++) {
    $list = $functionsByDll[$index]
    for ($j = 0; $j -lt $list.Count; $j++) {
      $blobOffsets[('{0}|{1}' -f $index, $j)] = $blobBase + $cursor
      $cursor = $cursor + (2 + ([string]$list[$j]).Length + 1)
      if (($cursor % 2) -ne 0) { $cursor++ }
    }
  }
  $textSize = $blobBase + $cursor

  $text = New-Object 'byte[]' $textSize
  for ($i = 0; $i -lt $text.Length; $i++) { $text[$i] = 0 }

  for ($index = 0; $index -lt $Imports.Count; $index++) {
    $descriptor = $index * 20
    Set-TestUInt32 $text ($descriptor + 12) ($textRva + $nameOffsets[$index])
    if ($iltOffsets[$index] -gt 0) {
      $iltRva = $textRva + $iltOffsets[$index]
      Set-TestUInt32 $text $descriptor $iltRva
      Set-TestUInt32 $text ($descriptor + 16) $iltRva
    }
  }
  for ($index = 0; $index -lt $Imports.Count; $index++) {
    Set-TestAscii $text $nameOffsets[$index] $Imports[$index]
  }
  for ($index = 0; $index -lt $Imports.Count; $index++) {
    $list = $functionsByDll[$index]
    if ($list.Count -eq 0) { continue }
    for ($j = 0; $j -lt $list.Count; $j++) {
      $blob = $blobOffsets[('{0}|{1}' -f $index, $j)]
      Set-TestUInt32 $text ($iltOffsets[$index] + ($j * $width)) ($textRva + $blob)
      if ($is64) { Set-TestUInt32 $text ($iltOffsets[$index] + ($j * $width) + 4) 0 }
      Set-TestAscii $text ($blob + 2) ([string]$list[$j])
    }
  }

  $resourceRva = 0x2000
  $resource = $null
  if ($Manifest) { $resource = New-TestResourceBlob -Manifest $Manifest -ResourceRva $resourceRva }

  $resourceSize = 0
  if ($resource) { $resourceSize = $resource.Length }

  $bytes = New-Object 'byte[]' ($rawStart + $textSize + $resourceSize)
  for ($i = 0; $i -lt $bytes.Length; $i++) { $bytes[$i] = 0 }

  $bytes[0] = 0x4d
  $bytes[1] = 0x5a
  Set-TestUInt32 $bytes 0x3c $peOffset
  $bytes[$peOffset] = 0x50
  $bytes[$peOffset + 1] = 0x45

  Set-TestUInt16 $bytes $coffOffset $machineValue
  Set-TestUInt16 $bytes ($coffOffset + 2) $sectionCount
  Set-TestUInt16 $bytes ($coffOffset + 16) $optionalSize
  Set-TestUInt16 $bytes ($coffOffset + 18) 0x0122

  $magic = 0x20b
  if (-not $is64) { $magic = 0x10b }
  Set-TestUInt16 $bytes $optionalOffset $magic

  $osOffset = 38
  $subsystemOffset = 46
  $dataDirOffset = 96
  $numberOfDirsOffset = 92
  if ($is64) {
    $osOffset = 40
    $subsystemOffset = 48
    $dataDirOffset = 112
    $numberOfDirsOffset = 108
  }

  $osParts = @($OsVersion -split '[.]')
  Set-TestUInt16 $bytes ($optionalOffset + $osOffset) ([int]$osParts[0])
  if ($osParts.Count -gt 1) { Set-TestUInt16 $bytes ($optionalOffset + $osOffset + 2) ([int]$osParts[1]) }
  $subParts = @($SubsystemVersion -split '[.]')
  Set-TestUInt16 $bytes ($optionalOffset + $subsystemOffset) ([int]$subParts[0])
  if ($subParts.Count -gt 1) { Set-TestUInt16 $bytes ($optionalOffset + $subsystemOffset + 2) ([int]$subParts[1]) }
  Set-TestUInt16 $bytes ($optionalOffset + 68) $subsystemValue
  Set-TestUInt32 $bytes ($optionalOffset + 56) 0x4000
  Set-TestUInt32 $bytes ($optionalOffset + $numberOfDirsOffset) 16

  # data directory 1: imports
  $importDir = $optionalOffset + $dataDirOffset + 8
  Set-TestUInt32 $bytes $importDir $textRva
  Set-TestUInt32 $bytes ($importDir + 4) (($Imports.Count + 1) * 20)

  # data directory 2: resources
  if ($resource) {
    $resourceDir = $optionalOffset + $dataDirOffset + 16
    Set-TestUInt32 $bytes $resourceDir $resourceRva
    Set-TestUInt32 $bytes ($resourceDir + 4) $resourceSize
  }

  # .text section header
  Set-TestAscii $bytes $sectionTable '.text'
  Set-TestUInt32 $bytes ($sectionTable + 8) $textSize
  Set-TestUInt32 $bytes ($sectionTable + 12) $textRva
  Set-TestUInt32 $bytes ($sectionTable + 16) $textSize
  Set-TestUInt32 $bytes ($sectionTable + 20) $rawStart
  Set-TestUInt32 $bytes ($sectionTable + 36) 0x60000020

  if ($resource) {
    $resourceHeader = $sectionTable + 40
    Set-TestAscii $bytes $resourceHeader '.rsrc'
    Set-TestUInt32 $bytes ($resourceHeader + 8) $resourceSize
    Set-TestUInt32 $bytes ($resourceHeader + 12) $resourceRva
    Set-TestUInt32 $bytes ($resourceHeader + 16) $resourceSize
    Set-TestUInt32 $bytes ($resourceHeader + 20) ($rawStart + $textSize)
    Set-TestUInt32 $bytes ($resourceHeader + 36) 0x40000040
  }

  for ($i = 0; $i -lt $textSize; $i++) { $bytes[$rawStart + $i] = $text[$i] }
  if ($resource) {
    for ($i = 0; $i -lt $resource.Length; $i++) { $bytes[$rawStart + $textSize + $i] = $resource[$i] }
  }

  $parent = Split-Path -Parent $Path
  if ($parent -and -not (Test-Path -LiteralPath $parent)) {
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
  }
  [System.IO.File]::WriteAllBytes($Path, $bytes)
  [void](Update-MsoaPeChecksum -Path $Path)
  return $Path
}

function New-TestManifestXml {
  param(
    [string]$MaxVersionTested = '10.0.22621.0',
    [string]$Level = 'asInvoker',
    [string]$SupportedOs = '{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}'
  )
  return @"
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <assemblyIdentity type="win32" name="MSoA.TestApp" version="1.0.0.0" processorArchitecture="amd64"/>
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
    <security>
      <requestedPrivileges>
        <requestedExecutionLevel level="$Level" uiAccess="false"/>
      </requestedPrivileges>
    </security>
  </trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1">
    <application>
      <supportedOS Id="$SupportedOs"/>
      <maxversiontested Id="$MaxVersionTested"/>
    </application>
  </compatibility>
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings>
      <dpiAware xmlns="http://schemas.microsoft.com/SMI/2005/WindowsSettings">true</dpiAware>
      <longPathAware xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">true</longPathAware>
    </windowsSettings>
  </application>
</assembly>
"@
}

# New-TestMsix <path> — a package that asks for a newer Windows than the runner.
function New-TestMsix {
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [string]$MinVersion = '10.0.22000.0',
    [string]$MaxTested = '10.0.22621.0',
    [string]$Name = 'MSoA.TestPackage',
    [string]$Version = '1.2.3.0'
  )

  Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
  Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue

  $parent = Split-Path -Parent $Path
  if ($parent -and -not (Test-Path -LiteralPath $parent)) {
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
  }
  if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }

  $manifest = @"
<?xml version="1.0" encoding="utf-8"?>
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10"
         xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10"
         xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities">
  <Identity Name="$Name" Publisher="CN=MSoA Test" Version="$Version" ProcessorArchitecture="x64"/>
  <Properties>
    <DisplayName>MSoA Test Package</DisplayName>
    <PublisherDisplayName>MSoA</PublisherDisplayName>
    <Description>A package for the test suite</Description>
    <Logo>Assets\logo.png</Logo>
  </Properties>
  <Dependencies>
    <TargetDeviceFamily Name="Windows.Desktop" MinVersion="$MinVersion" MaxVersionTested="$MaxTested"/>
    <PackageDependency Name="Microsoft.VCLibs.140.00" MinVersion="14.0.30704.0" Publisher="CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US"/>
  </Dependencies>
  <Applications>
    <Application Id="App" Executable="VFS\TestApp.exe" EntryPoint="Windows.FullTrustApplication">
      <uap:VisualElements DisplayName="MSoA Test Package" Description="Test" BackgroundColor="transparent" Square150x150Logo="Assets\logo.png" Square44x44Logo="Assets\logo.png"/>
    </Application>
  </Applications>
  <Capabilities>
    <rescap:Capability Name="runFullTrust"/>
  </Capabilities>
</Package>
"@

  $contentTypes = @"
<?xml version="1.0" encoding="utf-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="xml" ContentType="application/vnd.ms-appx.manifest+xml"/>
  <Default Extension="exe" ContentType="application/octet-stream"/>
</Types>
"@

  $blockMap = @"
<?xml version="1.0" encoding="utf-8"?>
<BlockMap xmlns="http://schemas.microsoft.com/appx/2010/blockmap" HashMethod="http://www.w3.org/2001/04/xmlenc#sha256">
  <File Name="AppxManifest.xml" Size="1" LfhSize="1"/>
</BlockMap>
"@

  $archive = [System.IO.Compression.ZipFile]::Open($Path, [System.IO.Compression.ZipArchiveMode]::Create)
  try {
    foreach ($entry in @(
        @('[Content_Types].xml', $contentTypes),
        @('AppxManifest.xml', $manifest),
        @('AppxBlockMap.xml', $blockMap),
        @('AppxSignature.p7x', 'not a real signature'),
        @('VFS/TestApp.exe', 'not a real executable'))) {
      $item = $archive.CreateEntry([string]$entry[0])
      $writer = New-Object System.IO.StreamWriter($item.Open())
      $writer.Write([string]$entry[1])
      $writer.Dispose()
    }
  }
  finally {
    $archive.Dispose()
  }
  return $Path
}

# New-TestSystemDirectory <path> — a fake %SystemRoot%\System32.
function New-TestSystemDirectory {
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [string[]]$Dlls = @('KERNEL32.dll', 'USER32.dll', 'msvcrt.dll')
  )
  if (-not (Test-Path -LiteralPath $Path)) { New-Item -ItemType Directory -Path $Path -Force | Out-Null }
  foreach ($dll in $Dlls) {
    $file = Join-Path $Path $dll
    if (-not (Test-Path -LiteralPath $file)) {
      Set-Content -LiteralPath $file -Value 'not a real DLL' -Encoding ASCII
    }
  }
  return $Path
}
