# MSoA for Windows — MSoA-0.5B, the optimiser.
#
# "msoa ottimizza build" is the whole interface. The assistant recognises the
# verb, profiles the payload, asks its distilled model which zip plan wins for
# the objective it heard, runs that plan, verifies the archive and reports what
# it saved.
#
# The model is the same one the macOS build runs: data/ai/student.tsv, 785
# parameters, downloaded from https://huggingface.co/Ciao22/MSoA-0.5B by
# `msoa ai --pull`. The scorer is scored here in PowerShell instead of awk,
# because a stock Windows has no awk — same feature vector, same numbers.
#
# Everything here has to run on Windows PowerShell 2.0 (Windows XP SP3 and a
# stock Windows 7) as well as 5.1 and 7, so: no ternaries, no [ordered] or
# [pscustomobject], no JSON cmdlets, and no assumption that
# System.IO.Compression or a bsdtar is present.

$script:MsoaAiHfBase = 'https://huggingface.co/Ciao22/MSoA-0.5B/resolve/main'
$script:MsoaAiTar = $null        # $true when a bsdtar can write zip at a chosen level
$script:MsoaAiTarBzip2 = $null   # ... and whether it can write bzip2 inside zip

# The feature order of lib/msoa/ai/features.py. The weights are stored in this
# order, and the macOS awk runtime builds the same vector by name.
$script:MsoaAiFeatures = @(
  'bias', 'log_size', 'entries', 'is_dir', 'is_zip', 'is_dmg', 'is_iso',
  'is_exe', 'is_app', 'is_file', 'text_ratio', 'gzip_ratio', 'cores',
  'goal_size', 'goal_speed', 'goal_balanced', 'plan_level', 'plan_store',
  'plan_bzip2', 'x_gz_level', 'x_gz_store', 'x_gz_bzip2',
  'x_goal_size_level', 'x_goal_speed_level', 'x_goal_speed_store',
  'x_goal_speed_bzip2', 'x_goal_size_bzip2', 'x_size_level', 'x_size_store',
  'x_size_bzip2'
)

# The plans the macOS build ranks. Which of them this host can really run is
# decided once, by trying: plain .NET zip has no level knob and no bzip2.
$script:MsoaAiPlans = @(
  (New-Object PSObject -Property @{ Level = 0; Method = 'store' }),
  (New-Object PSObject -Property @{ Level = 1; Method = 'deflate' }),
  (New-Object PSObject -Property @{ Level = 6; Method = 'deflate' }),
  (New-Object PSObject -Property @{ Level = 9; Method = 'deflate' }),
  (New-Object PSObject -Property @{ Level = 9; Method = 'bzip2' })
)

$script:MsoaAiVerbs = @(
  'optimize', 'optimise', 'optimizer', 'optimiser', 'ai',
  'ottimizza', 'ottimizzazione', 'comprimi', 'alleggerisci', 'snellisci',
  'riduci', 'slim', 'shrink', 'velocizza'
)

# ---------------------------------------------------------------------------
# the model file
# ---------------------------------------------------------------------------

function Get-MsoaAiModelPath {
  if ($env:MSOA_AI_MODEL) { return $env:MSOA_AI_MODEL }
  $base = $script:MsoaDataDir
  if (-not $base) { $base = Join-Path $script:MsoaRoot 'data' }
  $dir = Join-Path $base 'ai'
  $candidate = Join-Path $dir 'student.tsv'
  if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
  return $candidate
}

function Format-MsoaAiBytes {
  param([long]$Bytes = 0)
  if ($Bytes -ge 1048576) { return ('{0:N1} MB' -f ($Bytes / 1048576.0)) }
  if ($Bytes -ge 1024) { return ('{0:N1} KB' -f ($Bytes / 1024.0)) }
  return ('{0} B' -f $Bytes)
}

# Read-MsoaAiModel — parse DIMS / W<n> / B<n> into layer-indexed hashtables.
# The two promises the model has to keep are checked here: the shape starts at
# 30 inputs and ends at one output, and every number is a finite double.
function Read-MsoaAiModel {
  param([string]$Path = '')

  if (-not $Path) { $Path = Get-MsoaAiModelPath }
  $model = @{
    Path    = $Path
    Dims    = @()
    W       = @{}
    B       = @{}
    Params  = 0
    Problem = ''
  }
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    $model.Problem = ('no model at {0}' -f $Path)
    return $model
  }

  $culture = [System.Globalization.CultureInfo]::InvariantCulture
  foreach ($line in [System.IO.File]::ReadAllLines($Path)) {
    if (-not $line) { continue }
    if ($line.StartsWith('#')) { continue }
    $fields = $line.Split("`t")
    if ($fields.Count -lt 2) { continue }
    if ($fields[0] -eq 'DIMS') {
      $dims = @()
      for ($i = 1; $i -lt $fields.Count; $i++) { $dims += [int]$fields[$i] }
      $model.Dims = $dims
      continue
    }
    if ($fields[0] -match '^W([0-9]+)$') {
      $layer = $Matches[1]
      $value = 0.0
      if (-not [double]::TryParse($fields[3], [System.Globalization.NumberStyles]::Float, $culture, [ref]$value)) {
        if (-not [double]::TryParse($fields[3], [ref]$value)) { $model.Problem = ('bad weight: {0}' -f $line); return $model }
      }
      if ([double]::IsNaN($value) -or [double]::IsInfinity($value)) {
        $model.Problem = ('bad weight: {0}' -f $line)
        return $model
      }
      $model.W[$layer + ':' + $fields[1] + ':' + $fields[2]] = $value
      $model.Params = $model.Params + 1
      continue
    }
    if ($fields[0] -match '^B([0-9]+)$') {
      $layer = $Matches[1]
      $value = 0.0
      if (-not [double]::TryParse($fields[2], [System.Globalization.NumberStyles]::Float, $culture, [ref]$value)) {
        if (-not [double]::TryParse($fields[2], [ref]$value)) { $model.Problem = ('bad bias: {0}' -f $line); return $model }
      }
      if ([double]::IsNaN($value) -or [double]::IsInfinity($value)) {
        $model.Problem = ('bad bias: {0}' -f $line)
        return $model
      }
      $model.B[$layer + ':' + $fields[1]] = $value
      $model.Params = $model.Params + 1
      continue
    }
  }

  if ($model.Dims.Count -lt 2) { $model.Problem = 'no DIMS line' }
  elseif ($model.Dims[0] -ne 30) { $model.Problem = ('{0} inputs, expected 30' -f $model.Dims[0]) }
  elseif ($model.Dims[$model.Dims.Count - 1] -ne 1) { $model.Problem = 'the model does not end in one output' }
  return $model
}

function Format-MsoaAiDims {
  param($Model)
  $parts = @()
  foreach ($dim in $Model.Dims) { $parts += [string]$dim }
  if ($parts.Count -eq 0) { return 'unknown shape' }
  return ($parts -join ' -> ')
}

# Invoke-MsoaAiPull — fetch the published model, keep the old one on any doubt.
function Invoke-MsoaAiPull {
  $path = Get-MsoaAiModelPath
  $base = $env:MSOA_AI_HF
  if (-not $base) { $base = $script:MsoaAiHfBase }
  $uri = $base.TrimEnd('/') + '/student.tsv'

  $dir = Split-Path -Parent $path
  if ($dir -and -not (Test-Path -LiteralPath $dir)) {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
  }
  $temp = $path + '.pull.' + $PID
  # A mirror can also be a folder (file://, a drive, a relative path): offline
  # installs and the tests use that instead of standing up a server.
  $localBase = ''
  if ($base -match '^file://(.+)$') { $localBase = $Matches[1] }
  elseif ($base -match '^[A-Za-z]:[\\/]' -or $base -match '^[\\/]' -or $base -match '^\.\.?[\\/]') { $localBase = $base }

  if ($localBase) {
    $localFile = Join-Path $localBase 'student.tsv'
    if (-not (Test-Path -LiteralPath $localFile -PathType Leaf)) {
      Write-MsoaWarn ('no student.tsv in {0}; keeping the current model' -f $localBase)
      return $false
    }
    Copy-Item -LiteralPath $localFile -Destination $temp -Force
  }
  elseif (-not (Get-MsoaNetFetch -Uri $uri -OutFile $temp)) {
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
    Write-MsoaWarn ('could not download {0}' -f $uri)
    return $false
  }

  # A download is not a model until it parses: shape, finite numbers, and the
  # exact parameter count the header advertises.
  $candidate = Read-MsoaAiModel -Path $temp
  if ($candidate.Problem) {
    Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
    Write-MsoaWarn ('{0} is not an MSoA-0.5B student ({1}); keeping the current model' -f $uri, $candidate.Problem)
    return $false
  }

  $current = Read-MsoaAiModel -Path $path
  $same = $false
  if (-not $current.Problem) {
    $a = [System.IO.File]::ReadAllBytes($path)
    $b = [System.IO.File]::ReadAllBytes($temp)
    if ($a.Length -eq $b.Length) {
      $same = $true
      for ($i = 0; $i -lt $a.Length; $i++) {
        if ($a[$i] -ne $b[$i]) { $same = $false; break }
      }
    }
  }
  if ($same) {
    Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
    Write-MsoaOk ('model: {0} parameters, {1} (up to date)' -f $candidate.Params, (Format-MsoaAiDims -Model $candidate))
    return $true
  }

  if (-not $current.Problem) { Copy-Item -LiteralPath $path -Destination ($path + '.bak') -Force }
  Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  Move-Item -LiteralPath $temp -Destination $path -Force
  if ($current.Problem) {
    Write-MsoaOk ('model: {0} parameters, {1}' -f $candidate.Params, (Format-MsoaAiDims -Model $candidate))
  }
  else {
    Write-MsoaOk ('model: {0} parameters, {1} (replaced; previous kept as student.tsv.bak)' -f $candidate.Params, (Format-MsoaAiDims -Model $candidate))
  }
  return $true
}

# ---------------------------------------------------------------------------
# profiling the payload
# ---------------------------------------------------------------------------

# Get-MsoaAiChunks — the macOS sampler, byte for byte: up to $Chunks windows of
# $Chunk bytes spread from the start to the end of the file, or the whole file
# when it is no bigger than that. Reading the head instead would call a file
# that is half text and half random "compressible".
function Get-MsoaAiChunks {
  param([string]$Path, [long]$Size = 0, [int]$Chunks = 16, [int]$Chunk = 4096)

  if ($Size -le 0) { return , (New-Object byte[] 0) }
  $stream = [System.IO.File]::OpenRead($Path)
  try {
    if ($Size -le ($Chunks * $Chunk)) {
      $buffer = New-Object byte[] ([int]$Size)
      $read = $stream.Read($buffer, 0, [int]$Size)
      if ($read -le 0) { return , (New-Object byte[] 0) }
      $out = New-Object byte[] $read
      [System.Array]::Copy($buffer, $out, $read)
      return , $out
    }
    $buffer = New-Object byte[] ($Chunk * $Chunks)
    $position = 0
    for ($i = 0; $i -lt $Chunks; $i++) {
      $span = $Size - $Chunk
      if ($span -lt 1) { $span = 1 }
      $offset = 0
      if ($Chunks -gt 1) { $offset = [long](($span * $i) / ($Chunks - 1)) }
      else { $offset = [long]([Math]::Floor($span / 2)) }
      $stream.Position = $offset
      $read = $stream.Read($buffer, $position, $Chunk)
      $position = $position + $read
    }
    $out = New-Object byte[] $position
    [System.Array]::Copy($buffer, $out, $position)
    return , $out
  }
  finally {
    $stream.Dispose()
  }
}

function Get-MsoaAiTextRatio {
  param([byte[]]$Bytes)
  if (-not $Bytes -or $Bytes.Length -eq 0) { return 0.5 }
  $text = 0
  foreach ($b in $Bytes) {
    if (($b -ge 32 -and $b -lt 127) -or $b -eq 9 -or $b -eq 10 -or $b -eq 13) { $text = $text + 1 }
  }
  return ($text / [double]$Bytes.Length)
}

# The mac build measures this with gzip -9. GZipStream has no level until .NET
# 4.5 and only Fastest/Optimal after that, so this is the framework default.
# tools/gzip-ratio-check.py measures the difference on the 54 training payloads
# (same 64 KiB sample): level 6 sits +0.0031 above level 9 on average, worst
# case +0.0139 on a 16 KiB source tree, and no plan choice changes in all 162
# payload/objective decisions. Calibrating was tried and is not worth it: the
# fit (ratio9 = 1.0055 * ratio6 - 0.0052) changes nothing either. The number
# that mattered was the sample size, which is why this reads 64 KiB like macOS.
function Get-MsoaAiGzipRatio {
  param([byte[]]$Bytes)
  if (-not $Bytes -or $Bytes.Length -eq 0) { return 0.5 }
  try {
    $memory = New-Object System.IO.MemoryStream
    $gzip = New-Object System.IO.Compression.GZipStream($memory, [System.IO.Compression.CompressionMode]::Compress)
    # Dispose closes the stream it was given, so the compressed size has to be
    # read after Flush and before Dispose.
    $compressed = 0
    try {
      $gzip.Write($Bytes, 0, $Bytes.Length)
      $gzip.Flush()
      $compressed = $memory.Length
    }
    finally {
      $gzip.Dispose()
    }
    $ratio = $compressed / [double]$Bytes.Length
    $memory.Dispose()
    if ($ratio -gt 1) { $ratio = 1 }
    if ($ratio -lt 0) { $ratio = 0 }
    return $ratio
  }
  catch {
    return 0.5
  }
}

function Get-MsoaAiKind {
  param([string]$Target)
  $name = [System.IO.Path]::GetFileName($Target)
  $extension = ''
  $dot = $name.LastIndexOf('.')
  if ($dot -ge 0 -and $dot -lt ($name.Length - 1)) { $extension = $name.Substring($dot + 1).ToLower() }
  if (@('zip', 'dmg', 'iso', 'exe', 'app', 'msix', 'appx', 'msixbundle') -contains $extension) { return $extension }
  return 'file'
}

function Get-MsoaAiProfile {
  param([string]$Target)

  $profile = @{
    Bytes     = 0
    Entries   = 0
    Kind      = 'file'
    TextRatio = 0.5
    GzipRatio = 0.5
    Cores     = 1
  }
  $cores = 1
  if ($env:NUMBER_OF_PROCESSORS) {
    try { $cores = [int]$env:NUMBER_OF_PROCESSORS } catch { $cores = 1 }
  }
  if ($cores -lt 1) { $cores = 1 }
  $profile.Cores = $cores

  # The sample the model was trained on: 64 KiB, in sixteen 4 KiB windows, and
  # for a tree one middle window from up to sixteen evenly spaced files.
  $limit = 65536
  $sample = New-Object byte[] $limit
  $taken = 0

  if (Test-Path -LiteralPath $Target -PathType Container) {
    $profile.Kind = 'dir'
    $files = @(Get-ChildItem -LiteralPath $Target -Recurse -Force -ErrorAction SilentlyContinue |
      Where-Object { -not $_.PSIsContainer } | Sort-Object -Property FullName)
    $profile.Entries = $files.Count
    foreach ($file in $files) { $profile.Bytes = $profile.Bytes + $file.Length }
    if ($files.Count -gt 0) {
      $step = [Math]::Floor($files.Count / 16)
      if ($step -lt 1) { $step = 1 }
      $index = 0
      $picked = 0
      while ($index -lt $files.Count -and $picked -lt 16) {
        $file = $files[$index]
        $part = Get-MsoaAiChunks -Path $file.FullName -Size $file.Length -Chunks 1 -Chunk 4096
        if ($part.Length -gt 0) {
          $copy = [Math]::Min($part.Length, $limit - $taken)
          if ($copy -gt 0) {
            [System.Array]::Copy($part, 0, $sample, $taken, $copy)
            $taken = $taken + $copy
          }
        }
        $index = $index + $step
        $picked = $picked + 1
        if ($taken -ge $limit) { break }
      }
    }
  }
  else {
    $profile.Kind = Get-MsoaAiKind -Target $Target
    $item = Get-Item -LiteralPath $Target
    $profile.Bytes = $item.Length
    $profile.Entries = 1
    $part = Get-MsoaAiChunks -Path $Target -Size $item.Length -Chunks 16 -Chunk 4096
    $taken = [Math]::Min($part.Length, $limit)
    if ($taken -gt 0) { [System.Array]::Copy($part, 0, $sample, 0, $taken) }
  }

  $bytes = New-Object byte[] $taken
  if ($taken -gt 0) { [System.Array]::Copy($sample, 0, $bytes, 0, $taken) }
  $profile.TextRatio = Get-MsoaAiTextRatio -Bytes $bytes
  $profile.GzipRatio = Get-MsoaAiGzipRatio -Bytes $bytes
  return $profile
}

# ---------------------------------------------------------------------------
# scoring
# ---------------------------------------------------------------------------

function Get-MsoaAiTanh {
  param([double]$Value)
  if ($Value -gt 20) { return 1.0 }
  if ($Value -lt -20) { return -1.0 }
  $e = [Math]::Exp(2 * $Value)
  return (($e - 1) / ($e + 1))
}

# Get-MsoaAiVector — the 30 features of features.py, in the same order.
function Get-MsoaAiVector {
  param($Profile, $Plan, [string]$Goal = 'balanced')

  $size = [double]$Profile.Bytes
  if ($size -lt 1) { $size = 1 }
  $entries = [double]$Profile.Entries
  if ($entries -lt 1) { $entries = 1 }
  $cores = [double]$Profile.Cores
  $kind = [string]$Profile.Kind
  $gz = [double]$Profile.GzipRatio
  if ($gz -lt 0) { $gz = 0 }
  if ($gz -gt 1) { $gz = 1 }
  $level = [double]$Plan.Level / 9.0
  $store = 0.0
  if ($Plan.Method -eq 'store' -or $Plan.Level -eq 0) { $store = 1.0 }
  $bzip2 = 0.0
  if ($Plan.Method -eq 'bzip2') { $bzip2 = 1.0 }
  $goalSize = 0.0
  if ($Goal -eq 'size') { $goalSize = 1.0 }
  $goalSpeed = 0.0
  if ($Goal -eq 'speed') { $goalSpeed = 1.0 }
  $logSize = [Math]::Log($size + 1) / [Math]::Log(2) / 24.0
  if ($logSize -gt 1) { $logSize = 1 }
  $entryFeature = $entries / 2000.0
  if ($entryFeature -gt 1) { $entryFeature = 1 }
  $coreFeature = ($cores - 1) / 8.0
  if ($coreFeature -lt 0) { $coreFeature = 0 }
  if ($coreFeature -gt 1) { $coreFeature = 1 }

  $values = @{
    'bias'                 = 1.0
    'log_size'             = $logSize
    'entries'              = $entryFeature
    'is_dir'               = $(if ($kind -eq 'dir') { 1.0 } else { 0.0 })
    'is_zip'               = $(if ($kind -eq 'zip') { 1.0 } else { 0.0 })
    'is_dmg'               = $(if ($kind -eq 'dmg') { 1.0 } else { 0.0 })
    'is_iso'               = $(if ($kind -eq 'iso') { 1.0 } else { 0.0 })
    'is_exe'               = $(if ($kind -eq 'exe' -or $kind -eq 'msix' -or $kind -eq 'appx' -or $kind -eq 'msixbundle') { 1.0 } else { 0.0 })
    'is_app'               = $(if ($kind -eq 'app') { 1.0 } else { 0.0 })
    'is_file'              = $(if ($kind -eq 'file') { 1.0 } else { 0.0 })
    'text_ratio'           = [double]$Profile.TextRatio
    'gzip_ratio'           = $gz
    'cores'                = $coreFeature
    'goal_size'            = $goalSize
    'goal_speed'           = $goalSpeed
    'goal_balanced'        = $(if ($Goal -eq 'balanced') { 1.0 } else { 0.0 })
    'plan_level'           = $level
    'plan_store'           = $store
    'plan_bzip2'           = $bzip2
    'x_gz_level'           = $gz * $level
    'x_gz_store'           = $gz * $store
    'x_gz_bzip2'           = $gz * $bzip2
    'x_goal_size_level'    = $goalSize * $level
    'x_goal_speed_level'   = $goalSpeed * $level
    'x_goal_speed_store'   = $goalSpeed * $store
    'x_goal_speed_bzip2'   = $goalSpeed * $bzip2
    'x_goal_size_bzip2'    = $goalSize * $bzip2
    'x_size_level'         = $logSize * $level
    'x_size_store'         = $logSize * $store
    'x_size_bzip2'         = $logSize * $bzip2
  }

  $vector = New-Object double[] $script:MsoaAiFeatures.Count
  for ($i = 0; $i -lt $script:MsoaAiFeatures.Count; $i++) {
    $vector[$i] = [double]$values[$script:MsoaAiFeatures[$i]]
  }
  return , $vector
}

# Invoke-MsoaAiScore — the tanh MLP, layer sizes read from DIMS.
function Invoke-MsoaAiScore {
  param($Model, [double[]]$Vector)

  $layerCount = $Model.Dims.Count - 1
  $current = $Vector
  for ($layer = 1; $layer -le $layerCount; $layer++) {
    $inputs = $Model.Dims[$layer - 1]
    $outputs = $Model.Dims[$layer]
    $next = New-Object double[] $outputs
    $key = [string]$layer
    for ($j = 1; $j -le $outputs; $j++) {
      $sum = [double]$Model.B[$key + ':' + $j]
      for ($i = 1; $i -le $inputs; $i++) {
        $sum = $sum + ([double]$Model.W[$key + ':' + $j + ':' + $i]) * $current[$i - 1]
      }
      if ($layer -lt $layerCount) { $next[$j - 1] = Get-MsoaAiTanh -Value $sum }
      else { $next[$j - 1] = $sum }
    }
    $current = $next
  }
  return $current[0]
}

# Get-MsoaAiCandidates — the plans this host can really execute.
function Get-MsoaAiCandidates {
  $plans = @()
  foreach ($plan in $script:MsoaAiPlans) {
    if ($plan.Method -eq 'bzip2' -and -not (Test-MsoaAiTar -Bzip2)) { continue }
    if ($plan.Method -eq 'deflate' -and -not (Test-MsoaAiTar)) {
      # Without a level knob every deflate level writes the same bytes, so
      # offering four of them would be four names for one plan.
      if ($plan.Level -ne 6) { continue }
    }
    $plans += $plan
  }
  return $plans
}

# ---------------------------------------------------------------------------
# writing the archive
# ---------------------------------------------------------------------------

# Test-MsoaAiTar — can a bsdtar here write zip with a chosen method and level?
# Proved once with a real file; GNU tar cannot write zip at all, so the answer
# there is no and the .NET writer is used instead.
function Test-MsoaAiTar {
  param([switch]$Bzip2)

  if ($null -ne $script:MsoaAiTar) {
    if ($Bzip2) { return [bool]$script:MsoaAiTarBzip2 }
    return [bool]$script:MsoaAiTar
  }
  $script:MsoaAiTar = $false
  $script:MsoaAiTarBzip2 = $false

  $tar = Get-Command 'tar' -ErrorAction SilentlyContinue
  if (-not $tar) { return $false }

  $dir = New-MsoaTempDir
  $probe = Join-Path $dir 'probe.txt'
  Write-MsoaTextFile -Path $probe -Text ('msoa-ai probe ' + ('compressible text ' * 40))
  $zip = Join-Path $dir 'probe.zip'

  Push-Location -LiteralPath $dir
  try {
    & tar -a -c -f $zip --format zip --options 'zip:compression=deflate,zip:compression-level=9' 'probe.txt' 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $zip)) { $script:MsoaAiTar = $true }
  }
  catch {
    $script:MsoaAiTar = $false
  }
  finally {
    Pop-Location
  }
  if (-not $script:MsoaAiTar) { return $false }

  $zip2 = Join-Path $dir 'probe-bzip2.zip'
  Push-Location -LiteralPath $dir
  try {
    & tar -a -c -f $zip2 --format zip --options 'zip:compression=bzip2' 'probe.txt' 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $zip2)) { $script:MsoaAiTarBzip2 = $true }
  }
  catch {
    $script:MsoaAiTarBzip2 = $false
  }
  finally {
    Pop-Location
  }
  if ($Bzip2) { return [bool]$script:MsoaAiTarBzip2 }
  return [bool]$script:MsoaAiTar
}

function New-MsoaAiArchive {
  param(
    [string]$Source = '',
    [string]$ZipPath = '',
    $Plan = $null,
    [switch]$StripJunk
  )

  $parent = Split-Path -Parent $ZipPath
  if ($parent -and -not (Test-Path -LiteralPath $parent)) {
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
  }
  if (Test-Path -LiteralPath $ZipPath) { Remove-Item -LiteralPath $ZipPath -Force }

  $isDir = Test-Path -LiteralPath $Source -PathType Container

  if (Test-MsoaAiTar) {
    $option = 'zip:compression=deflate,zip:compression-level=' + $Plan.Level
    if ($Plan.Method -eq 'store') { $option = 'zip:compression=store' }
    if ($Plan.Method -eq 'bzip2') { $option = 'zip:compression=bzip2' }
    $excludes = @()
    if ($StripJunk) { $excludes = @('--exclude', '*.DS_Store', '--exclude', '__MACOSX/*') }
    if ($isDir) {
      # The macOS build runs `zip -r out.zip .` from inside the tree: the
      # contents land at the root with no "./" prefix, and every directory gets
      # its own entry. Handing bsdtar the top-level names (it recurses into them)
      # produces exactly that layout, where passing "." would write "./" and
      # "./name" — a different archive for the same tree.
      $root = $Source
      $entries = @(Get-ChildItem -LiteralPath $Source -Force |
        Sort-Object -Property Name | ForEach-Object { $_.Name })
    }
    else {
      $root = Split-Path -Parent $Source
      if (-not $root) { $root = (Get-Location).Path }
      $entries = @([System.IO.Path]::GetFileName($Source))
    }
    $code = 1
    if ($entries.Count -gt 0) {
      $arguments = @('-C', $root, '-a', '-c', '-f', $ZipPath, '--format', 'zip',
        '--options', $option) + $excludes + $entries
      try {
        & tar @arguments 2>$null | Out-Null
        $code = $LASTEXITCODE
      }
      catch {
        $code = 1
      }
    }
    if ($code -eq 0 -and (Test-Path -LiteralPath $ZipPath)) { return }
    Remove-Item -LiteralPath $ZipPath -Force -ErrorAction SilentlyContinue
  }

  # The .NET writer: no level knob, but the same layout as Info-ZIP — contents
  # at the root, one entry per directory (empty ones included), and for a single
  # file just its name.
  if ('System.IO.Compression.ZipFile' -as [type]) {
    Add-Type -AssemblyName 'System.IO.Compression' -ErrorAction SilentlyContinue
    Add-Type -AssemblyName 'System.IO.Compression.FileSystem' -ErrorAction SilentlyContinue
    $level = [System.IO.Compression.CompressionLevel]::Optimal
    if ($Plan.Method -eq 'store') { $level = [System.IO.Compression.CompressionLevel]::NoCompression }
    $archive = [System.IO.Compression.ZipFile]::Open($ZipPath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
      if ($isDir) {
        $prefix = $Source.TrimEnd('\', '/').Length + 1
        $items = @(Get-ChildItem -LiteralPath $Source -Recurse -Force | Sort-Object -Property FullName)
        foreach ($item in $items) {
          if ($StripJunk -and (Test-MsoaAiJunk -Path $item.FullName)) { continue }
          $relative = $item.FullName.Substring($prefix) -replace '\\', '/'
          if ($item.PSIsContainer) {
            [void]$archive.CreateEntry($relative + '/')
          }
          else {
            [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $item.FullName, $relative, $level) | Out-Null
          }
        }
      }
      else {
        $name = [System.IO.Path]::GetFileName($Source)
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $Source, $name, $level) | Out-Null
      }
    }
    finally { $archive.Dispose() }
    return
  }

  # Explorer's own zip on XP, which cannot set a level or add empty folders.
  New-MsoaConvertArchive -Source $Source -ZipPath $ZipPath
}

function Test-MsoaAiJunk {
  param([string]$Path)
  $name = [System.IO.Path]::GetFileName($Path)
  if ($name -eq '.DS_Store') { return $true }
  if ($Path -match '[\\/]__MACOSX[\\/]') { return $true }
  return $false
}

function Test-MsoaAiArchive {
  param([string]$ZipPath)

  if (-not (Test-Path -LiteralPath $ZipPath)) { return 0 }
  try {
    Add-Type -AssemblyName 'System.IO.Compression' -ErrorAction Stop
    Add-Type -AssemblyName 'System.IO.Compression.FileSystem' -ErrorAction Stop
    $archive = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
      $count = @($archive.Entries).Count
    }
    finally { $archive.Dispose() }
    return $count
  }
  catch {
    $tar = Get-Command 'tar' -ErrorAction SilentlyContinue
    if ($tar) {
      $listing = @(& tar -t -f $ZipPath 2>$null)
      if ($LASTEXITCODE -eq 0) { return $listing.Count }
    }
    return -1
  }
}

# ---------------------------------------------------------------------------
# the command
# ---------------------------------------------------------------------------

# Test-MsoaAiRequest — does this sentence ask for an optimisation?
function Test-MsoaAiRequest {
  param([string]$Text = '')
  if (-not $Text) { return $false }
  $lower = $Text.ToLower()
  foreach ($verb in $script:MsoaAiVerbs) {
    if ($lower -match ('(^|[^a-z])' + $verb + '($|[^a-z])')) { return $true }
  }
  return $false
}

function Get-MsoaAiGoalFromWords {
  param([string]$Text = '')
  $lower = $Text.ToLower()
  if ($lower -match '(veloce|velocizza|fast|speed|quick|subito)') { return 'speed' }
  if ($lower -match '(piccol|comprimi|compress|small|size|spazio|space|minimo|shrink|slim)') { return 'size' }
  return 'balanced'
}

function Invoke-MsoaAiTraining {
  Write-MsoaError 'training needs python3 and the measurement tree, which the Windows port does not ship'
  Write-MsoaNote 'the trained model is one command away: msoa ai --pull'
  return 1
}

function Invoke-MsoaAi {
  param([string[]]$Arguments = @())

  $parsed = Get-MsoaParseOptions -Arguments $Arguments -ValueOptions @(
    '--goal', '--output', '-o'
  ) -FlagOptions @('--dry-run', '-n', '--force', '-f', '--strip-junk', '--json', '--pull', '--train', '--help', '-h')

  $options = $parsed.Options
  if ((Test-MsoaOption $options '--help') -or (Test-MsoaOption $options '-h')) {
    return (Show-MsoaHelp 'ai')
  }
  if (Test-MsoaOption $options '--pull') {
    Write-MsoaStep 'Downloading MSoA-0.5B from Hugging Face'
    if (Invoke-MsoaAiPull) { return 0 }
    Write-MsoaError 'the pre-trained model could not be fetched; the bundled copy still works'
    return 1
  }
  if (Test-MsoaOption $options '--train') { return (Invoke-MsoaAiTraining) }

  $target = ''
  $words = ''
  foreach ($argument in $parsed.Positional) {
    if (-not $target -and (Test-Path -LiteralPath $argument)) { $target = $argument }
    else { $words = $words + ' ' + $argument }
  }
  if (-not $target) {
    Stop-Msoa 'usage: msoa optimize <path> [--goal size|speed|balanced] [--dry-run] (see: msoa help ai)' 64
  }
  $target = Resolve-MsoaPath $target

  $goal = Get-MsoaOption $options '--goal'
  if ($goal) { $goal = $goal.ToLower() }
  if (-not $goal) { $goal = Get-MsoaAiGoalFromWords -Text $words }
  if (@('size', 'speed', 'balanced') -notcontains $goal) {
    Stop-Msoa (("ai: unknown goal '{0}' (use: size, speed, balanced)" -f $goal)) 64
  }

  $outputRoot = Get-MsoaOption $options '--output'
  if (-not $outputRoot) { $outputRoot = Get-MsoaOption $options '-o' }
  if (-not $outputRoot) { $outputRoot = $script:MsoaDefaultOutput }
  $outputRoot = Resolve-MsoaPath $outputRoot
  $dryRun = Test-MsoaOption $options '--dry-run'
  if (-not $dryRun) { $dryRun = Test-MsoaOption $options '-n' }
  $force = Test-MsoaOption $options '--force'
  if (-not $force) { $force = Test-MsoaOption $options '-f' }
  $strip = Test-MsoaOption $options '--strip-junk'
  $asJson = Test-MsoaOption $options '--json'

  $model = Read-MsoaAiModel
  if ($model.Problem) {
    Write-MsoaError ('no usable model: {0}' -f $model.Problem)
    Write-MsoaNote 'try: msoa ai --pull'
    return 1
  }

  $profile = Get-MsoaAiProfile -Target $target
  $candidates = Get-MsoaAiCandidates
  $ranked = @()
  foreach ($plan in $candidates) {
    $vector = Get-MsoaAiVector -Profile $profile -Plan $plan -Goal $goal
    $score = Invoke-MsoaAiScore -Model $model -Vector $vector
    $ranked += (New-Object PSObject -Property @{
        Score  = [double]$score
        Level  = [int]$plan.Level
        Method = [string]$plan.Method
      })
  }
  # Insertion sort, best first: five rows, and the order stays deterministic on
  # every PowerShell version (ties keep the stronger plan, as on macOS).
  $ordered = @()
  foreach ($row in $ranked) {
    $placed = $false
    $next = @()
    foreach ($existing in $ordered) {
      # -ge, not -gt: on an exact tie the stronger plan stays in front, which is
      # the same tie-break the macOS runtime uses.
      if (-not $placed -and $row.Score -ge $existing.Score) { $next += $row; $placed = $true }
      $next += $existing
    }
    if (-not $placed) { $next += $row }
    $ordered = $next
  }
  $best = $ordered[0]

  $name = [System.IO.Path]::GetFileName($target.TrimEnd('\', '/'))
  if (-not $name) { $name = 'payload' }
  $outPath = Join-Path $outputRoot ($name + '-optimized.zip')

  if (-not $asJson) {
    Write-MsoaHeading 'MSoA-0.5B'
    Write-MsoaField 'target' $target
    $payloadText = Format-MsoaAiBytes -Bytes $profile.Bytes
    if ($profile.Kind -eq 'dir') { $payloadText = ('dir, {0}, {1} files' -f $payloadText, $profile.Entries) }
    else { $payloadText = ('{0}, {1}' -f $profile.Kind, $payloadText) }
    Write-MsoaField 'payload' $payloadText
    Write-MsoaField 'objective' $goal
    # Invariant, like the numbers the macOS build prints with printf: the ratios
    # are read by the suite and by whoever compares the two builds, so a comma
    # from an Italian Windows would silently change the line.
    $reportCulture = [System.Globalization.CultureInfo]::InvariantCulture
    Write-MsoaField 'profile' ('text {0} / gzip {1} / cores {2}' -f $profile.TextRatio.ToString('N4', $reportCulture), $profile.GzipRatio.ToString('N4', $reportCulture), $profile.Cores)
    Write-MsoaField 'model' ('{0}, {1} parameters, {2}' -f [System.IO.Path]::GetFileName($model.Path), $model.Params, (Format-MsoaAiDims -Model $model))
    if (-not (Test-MsoaAiTar)) {
      Write-MsoaNote 'this host cannot set a deflate level, so the plans are store and the default deflate'
    }
    Write-MsoaLine ''
    Write-MsoaLine 'Candidate plans, best first'
    foreach ($row in $ordered) {
      Write-MsoaLine ('  {0,9:N4}  level {1} {2}' -f $row.Score, $row.Level, $row.Method)
    }
  }

  if ($dryRun) {
    if (-not $asJson) { Write-MsoaLine '' }
    if ($asJson) {
      Write-MsoaLine (Get-MsoaAiJson -Target $target -Goal $goal -Plan $best -Profile $profile -Output $outPath -BytesAfter 0 -Seconds 0 -DryRun $true)
    }
    else {
      Write-MsoaNote 'dry run: nothing was written'
      Write-MsoaNote ('the chosen plan is level {0} {1}' -f $best.Level, $best.Method)
    }
    return 0
  }

  if ((Test-Path -LiteralPath $outPath) -and -not $force) {
    Stop-Msoa (("output exists: {0} (use --force to replace it)" -f $outPath)) 1
  }

  if (-not $asJson) { Write-MsoaStep 'Packing with the chosen plan' }
  $watch = [System.Diagnostics.Stopwatch]::StartNew()
  New-MsoaAiArchive -Source $target -ZipPath $outPath -Plan $best -StripJunk:$strip
  $watch.Stop()

  if (-not (Test-Path -LiteralPath $outPath)) {
    Write-MsoaError 'the chosen plan failed to produce an archive'
    return 1
  }
  $bytesAfter = (Get-Item -LiteralPath $outPath).Length
  $entries = Test-MsoaAiArchive -ZipPath $outPath
  $verified = ($entries -gt 0)
  $ratio = 0.0
  if ($profile.Bytes -gt 0) { $ratio = 100.0 * $bytesAfter / $profile.Bytes }

  if ($asJson) {
    Write-MsoaLine (Get-MsoaAiJson -Target $target -Goal $goal -Plan $best -Profile $profile -Output $outPath -BytesAfter $bytesAfter -Seconds ([Math]::Round($watch.Elapsed.TotalSeconds, 2)) -DryRun $false)
    return 0
  }

  Write-MsoaOk ('wrote {0}' -f $outPath)
  Write-MsoaField 'size' ('{0} (was {1})' -f (Format-MsoaAiBytes -Bytes $bytesAfter), (Format-MsoaAiBytes -Bytes $profile.Bytes))
  Write-MsoaField 'time' ('{0} ms' -f [Math]::Round($watch.Elapsed.TotalMilliseconds))
  if ($verified) { Write-MsoaField 'verified' ('{0} entries readable' -f $entries) }
  else {
    Write-MsoaField 'verified' 'could not re-read the archive'
  }
  Write-MsoaField 'ratio' ('{0:N0}% of the original' -f $ratio)
  return 0
}

# Get-MsoaAiJson — the record, by hand: ConvertTo-Json is not on PowerShell 2.0.
function Get-MsoaAiJson {
  param(
    [string]$Target = '',
    [string]$Goal = 'balanced',
    $Plan = $null,
    $Profile = $null,
    [string]$Output = '',
    [long]$BytesAfter = 0,
    [double]$Seconds = 0,
    [bool]$DryRun = $false
  )
  $path = $Target -replace '\\', '\\' -replace '"', '\"'
  $outputPath = $Output -replace '\\', '\\' -replace '"', '\"'
  $dry = 'false'
  if ($DryRun) { $dry = 'true' }
  # JSON is read by other programs, so its numbers keep the dot: under an
  # Italian culture a decimal comma would sit next to the member comma.
  $jsonCulture = [System.Globalization.CultureInfo]::InvariantCulture
  $values = @(
    $path, $Goal, [string]$Plan.Level, $Plan.Method, $Plan.Score.ToString('F4', $jsonCulture),
    [string]$Profile.Bytes, [string]$BytesAfter, $Seconds.ToString('F2', $jsonCulture), $outputPath, $dry
  )
  return ('{{"target":"{0}","goal":"{1}","level":{2},"method":"{3}","score":{4},"bytes_before":{5},"bytes_after":{6},"seconds":{7},"output":"{8}","dry_run":{9}}}' -f $values)
}
