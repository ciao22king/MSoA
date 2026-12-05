# MSoA for Windows — MSoA-bench.
#
# The same twelve payloads, the same generator arithmetic, the same formulas and
# the same record as lib/msoa/86-bench.sh. That is the point: the two builds
# have to agree on which plan MSoA-0.5B picks for the same bytes, and the suites
# compare the digests and the decisions rather than trusting a claim.
#
#   msoa bench                 the table
#   msoa bench --json          the record
#   msoa bench --keep <dir>    keep the generated payloads

$script:MsoaBenchVersion = 1
$script:MsoaBenchTextUnit = "msoa bench payload, plan selection, measured bytes per level of deflate`n"

function Get-MsoaBenchCasesPath {
  $base = $script:MsoaDataDir
  if (-not $base) { $base = Join-Path $script:MsoaRoot 'data' }
  return (Join-Path (Join-Path $base 'bench') 'cases.tsv')
}

# Get-MsoaBenchCases — one object per line of cases.tsv, header dropped. The
# built-in list keeps an older install working when the file is missing.
function Get-MsoaBenchCases {
  $cases = @()
  $path = Get-MsoaBenchCasesPath
  if (Test-Path -LiteralPath $path -PathType Leaf) {
    $lines = @(Get-Content -LiteralPath $path)
    for ($i = 1; $i -lt $lines.Count; $i++) {
      $parts = [string]$lines[$i] -split "`t"
      if ($parts.Count -lt 4 -or -not $parts[0]) { continue }
      $cases += (New-Object PSObject -Property @{
          Id    = [string]$parts[0]
          Kind  = [string]$parts[1]
          Shape = [string]$parts[2]
          Size  = [int]$parts[3]
        })
    }
    if ($cases.Count -gt 0) { return $cases }
  }
  foreach ($row in @(
      'text-file file text 262144', 'text-dir dir text 262144',
      'source-file file source 524288', 'source-dir dir source 524288',
      'binary-file file binary 524288', 'binary-dir dir binary 524288',
      'skewed-file file skewed 524288', 'skewed-dir dir skewed 524288',
      'mixed-file file mixed 524288', 'mixed-dir dir mixed 524288',
      'zeros-file file zeros 131072', 'zeros-dir dir zeros 131072')) {
    $parts = $row -split ' '
    $cases += (New-Object PSObject -Property @{
        Id = $parts[0]; Kind = $parts[1]; Shape = $parts[2]; Size = [int]$parts[3]
      })
  }
  return $cases
}

# Get-MsoaBenchBytes — the payload, from the shape and the size alone.
#
# The incompressible part comes from a 31-bit linear congruential generator:
# x = (1103515245 * x + 12345) mod 2^31, one byte per step from the top. The
# perl generator in lib/msoa/86-bench.sh runs the same arithmetic, which is why
# both suites can compare an MD5 of the payload instead of trusting each other.
function Get-MsoaBenchBytes {
  param([string]$Shape = 'text', [int]$Size = 0)

  $buffer = New-Object byte[] $Size
  if ($Size -le 0) { return , $buffer }

  if ($Shape -eq 'zeros') { return , $buffer }

  if ($Shape -eq 'text') {
    $unit = [System.Text.Encoding]::ASCII.GetBytes($script:MsoaBenchTextUnit)
    for ($i = 0; $i -lt $Size; $i++) { $buffer[$i] = $unit[$i % $unit.Length] }
    return , $buffer
  }

  if ($Shape -eq 'source') {
    $offset = 0
    $index = 0
    while ($offset -lt $Size) {
      $line = ('def step_{0}(value):' -f ($index % 97)) + "`n" +
        ('    return value * {0} + {1}' -f ((($index % 13) + 1)), $index) + "`n"
      $bytes = [System.Text.Encoding]::ASCII.GetBytes($line)
      for ($i = 0; $i -lt $bytes.Length -and $offset -lt $Size; $i++) {
        $buffer[$offset] = $bytes[$i]
        $offset++
      }
      $index++
    }
    return , $buffer
  }

  $start = 0
  if ($Shape -eq 'mixed') {
    $half = [int][Math]::Floor($Size / 2)
    $unit = [System.Text.Encoding]::ASCII.GetBytes($script:MsoaBenchTextUnit)
    for ($i = 0; $i -lt $half; $i++) { $buffer[$i] = $unit[$i % $unit.Length] }
    $start = $half
  }
  elseif ($Shape -eq 'skewed') {
    # A tenth of text, the rest zeros: no generator here, the tail is sparse.
    $tenth = [int][Math]::Floor($Size / 10)
    $unit = [System.Text.Encoding]::ASCII.GetBytes($script:MsoaBenchTextUnit)
    for ($i = 0; $i -lt $tenth; $i++) { $buffer[$i] = $unit[$i % $unit.Length] }
    return , $buffer
  }
  elseif ($Shape -ne 'binary') {
    Stop-Msoa ('bench: unknown shape: {0}' -f $Shape)
  }

  $x = [long]12345 + $Size
  for ($i = $start; $i -lt $Size; $i++) {
    $x = (1103515245 * $x + 12345) % 2147483648
    $buffer[$i] = [byte]([Math]::Floor($x / 65536) % 256)
  }
  return , $buffer
}

function New-MsoaBenchPayload {
  param([string]$Shape = 'text', [int]$Size = 0, [string]$Path = '')

  $parent = Split-Path -Parent $Path
  if ($parent -and -not (Test-Path -LiteralPath $parent)) {
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
  }
  $bytes = Get-MsoaBenchBytes -Shape $Shape -Size $Size
  if (Test-Path -LiteralPath $Path -PathType Container) {
    $parts = 20
    $each = [int][Math]::Floor($Size / $parts)
    for ($i = 0; $i -lt $parts; $i++) {
      $offset = $i * $each
      $length = $each
      if ($i -eq $parts - 1) { $length = $Size - $offset }
      $slice = New-Object byte[] $length
      [System.Array]::Copy($bytes, $offset, $slice, 0, $length)
      $name = Join-Path $Path ('f{0:D2}.dat' -f $i)
      [System.IO.File]::WriteAllBytes($name, $slice)
    }
  }
  else {
    [System.IO.File]::WriteAllBytes($Path, $bytes)
  }
}

# Get-MsoaBenchDigest — one MD5 for the whole payload, files in name order.
function Get-MsoaBenchDigest {
  param([string]$Path = '')

  $sha = [System.Security.Cryptography.MD5]::Create()
  try {
    if (Test-Path -LiteralPath $Path -PathType Container) {
      $files = @(Get-ChildItem -LiteralPath $Path -Recurse -Force |
        Where-Object { -not $_.PSIsContainer } | Sort-Object -Property FullName)
      foreach ($file in $files) {
        $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
        [void]$sha.TransformBlock($bytes, 0, $bytes.Length, $bytes, 0)
      }
      [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
    }
    else {
      $bytes = [System.IO.File]::ReadAllBytes($Path)
      return ([System.BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').ToLower()
    }
    $hash = $sha.Hash
    $text = ''
    foreach ($b in $hash) { $text = $text + $b.ToString('x2') }
    return $text
  }
  finally { $sha.Dispose() }
}

# Get-MsoaBenchUtility — the objective's own formula, the one the labels use.
function Get-MsoaBenchUtility {
  param([double]$Payload = 1, [double]$Bytes = 1, [double]$Ms = 1,
    [double]$Slowest = 1, [string]$Goal = 'balanced')

  if ($Payload -lt 1) { $Payload = 1 }
  if ($Bytes -lt 1) { $Bytes = 1 }
  if ($Ms -lt 1) { $Ms = 1 }
  if ($Slowest -lt 1) { $Slowest = 1 }
  $gain = [Math]::Log($Payload / $Bytes)
  $speed = [Math]::Log($Slowest / $Ms)
  if ($Goal -eq 'size') { return ($gain + 0.02 * $speed) }
  if ($Goal -eq 'speed') { return ($speed + 0.25 * $gain) }
  return (0.5 * $gain + 0.5 * $speed)
}

function Format-MsoaBenchNumber {
  param([double]$Value = 0, [string]$Format = 'F4')
  return [string]::Format([System.Globalization.CultureInfo]::InvariantCulture,
    '{0:' + $Format + '}', $Value)
}

function Invoke-MsoaBench {
  param([string[]]$Arguments = @())

  $parsed = Get-MsoaParseOptions -Arguments $Arguments -ValueOptions @('--keep') `
    -FlagOptions @('--json', '--help', '-h')
  if ((Test-MsoaOption $parsed.Options '--help') -or (Test-MsoaOption $parsed.Options '-h')) {
    return (Show-MsoaHelp 'bench')
  }
  $asJson = Test-MsoaOption $parsed.Options '--json'
  $keep = Get-MsoaOption $parsed.Options '--keep'

  $model = Read-MsoaAiModel
  if ($model.Problem) {
    Write-MsoaError ('bench needs the model: {0}' -f $model.Problem)
    Write-MsoaNote 'try: msoa ai --pull'
    return 1
  }

  $tmp = New-MsoaTempDir
  $rows = @()
  $cases = @(Get-MsoaBenchCases)

  foreach ($case in $cases) {
    $caseDir = Join-Path $tmp $case.Id
    New-Item -ItemType Directory -Path $caseDir -Force | Out-Null
    if ($case.Kind -eq 'dir') {
      $payload = Join-Path $caseDir 'payload'
      New-Item -ItemType Directory -Path $payload -Force | Out-Null
      New-MsoaBenchPayload -Shape $case.Shape -Size $case.Size -Path $payload
    }
    else {
      $payload = Join-Path $caseDir 'payload.bin'
      New-MsoaBenchPayload -Shape $case.Shape -Size $case.Size -Path $payload
    }

    $digest = Get-MsoaBenchDigest -Path $payload
    $profile = Get-MsoaAiProfile -Target $payload
    $payloadBytes = [double]$profile.Bytes

    # Every plan this host can run, measured once for this payload.
    $measured = @()
    foreach ($plan in @(Get-MsoaAiCandidates)) {
      $archive = Join-Path $caseDir ('plan-{0}-{1}.zip' -f $plan.Level, $plan.Method)
      $watch = [System.Diagnostics.Stopwatch]::StartNew()
      New-MsoaAiArchive -Source $payload -ZipPath $archive -Plan $plan
      $watch.Stop()
      if (-not (Test-Path -LiteralPath $archive)) { continue }
      $measured += (New-Object PSObject -Property @{
          Level  = [int]$plan.Level
          Method = [string]$plan.Method
          Bytes  = [long](Get-Item -LiteralPath $archive).Length
          Ms     = [double][Math]::Round($watch.Elapsed.TotalMilliseconds, 3)
        })
    }
    if ($measured.Count -eq 0) {
      Write-MsoaError ('bench: no plan could be measured for {0}' -f $case.Id)
      return 1
    }

    foreach ($goal in @('size', 'speed', 'balanced')) {
      # The model's choice for this objective, from the same profile the CLI uses.
      $best = $null
      foreach ($plan in $measured) {
        $vector = Get-MsoaAiVector -Profile $profile -Plan $plan -Goal $goal
        $score = Invoke-MsoaAiScore -Model $model -Vector $vector
        if ($null -eq $best -or $score -gt $best.Score) {
          $best = (New-Object PSObject -Property @{
              Score = [double]$score; Level = [int]$plan.Level; Method = [string]$plan.Method
            })
        }
      }

      $slowest = 1.0
      foreach ($plan in $measured) { if ($plan.Ms -gt $slowest) { $slowest = $plan.Ms } }

      $bestUtility = -1e9
      $bestPlan = ''
      $bestBytes = 0
      $chosen = $null
      foreach ($plan in $measured) {
        $utility = Get-MsoaBenchUtility -Payload $payloadBytes -Bytes $plan.Bytes `
          -Ms $plan.Ms -Slowest $slowest -Goal $goal
        if ($plan.Level -eq $best.Level -and $plan.Method -eq $best.Method) { $chosen = $plan }
        if ($utility -gt $bestUtility) {
          $bestUtility = $utility
          $bestPlan = ('{0} {1}' -f $plan.Level, $plan.Method)
          $bestBytes = $plan.Bytes
        }
      }
      if ($null -eq $chosen) {
        $chosen = (New-Object PSObject -Property @{
            Level = $best.Level; Method = $best.Method; Bytes = [long]$payloadBytes; Ms = 0.0
          })
      }
      $chosenUtility = Get-MsoaBenchUtility -Payload $payloadBytes -Bytes $chosen.Bytes `
        -Ms $chosen.Ms -Slowest $slowest -Goal $goal
      $regret = $bestUtility - $chosenUtility
      if ($regret -lt 0) { $regret = 0 }
      $chosenPlan = ('{0} {1}' -f $chosen.Level, $chosen.Method)
      $exact = ($chosenPlan -eq $bestPlan)
      $over = 0.0
      if ($bestBytes -gt 0) { $over = ($chosen.Bytes / [double]$bestBytes) - 1 }

      $rows += (New-Object PSObject -Property @{
          Case    = [string]$case.Id
          Digest  = [string]$digest
          Goal    = [string]$goal
          Chosen  = [string]$chosenPlan
          Best    = [string]$bestPlan
          Exact   = [bool]$exact
          Regret  = [double]$regret
          Bytes   = [long]$chosen.Bytes
          BestBytes = [long]$bestBytes
          Ms      = [double]$chosen.Ms
          Over    = [double]$over
        })
    }
  }

  if ($asJson) {
    $records = @()
    foreach ($row in $rows) {
      $flag = 'false'
      if ($row.Exact) { $flag = 'true' }
      $records += ('{{"case":"{0}","digest":"{1}","objective":"{2}","chosen":"{3}","best":"{4}","exact":{5},"regret":{6},"bytes":{7},"bytes_best":{8},"ms":{9},"bytes_over_best":{10}}}' -f `
          $row.Case, $row.Digest, $row.Goal, $row.Chosen, $row.Best, $flag,
        (Format-MsoaBenchNumber -Value $row.Regret), $row.Bytes, $row.BestBytes,
        (Format-MsoaBenchNumber -Value $row.Ms -Format 'F3'),
        (Format-MsoaBenchNumber -Value $row.Over))
    }
    Write-MsoaLine ('{{"benchmark":"msoa-bench","version":{0},"platform":"{1}","model":{{"file":"{2}","parameters":{3}}},"cases":{4},"objectives":["size","speed","balanced"],"rows":[{5}]}}' -f `
        $script:MsoaBenchVersion, 'windows', [System.IO.Path]::GetFileName($model.Path),
      $model.Params, $cases.Count, ($records -join ','))
    return 0
  }

  Write-MsoaStep 'MSoA-bench'
  Write-MsoaField 'cases' ('{0} (six shapes, a file and a tree each)' -f $cases.Count)
  Write-MsoaField 'model' ('{0}, {1} parameters' -f [System.IO.Path]::GetFileName($model.Path), $model.Params)
  $planNames = @()
  foreach ($plan in @(Get-MsoaAiCandidates)) { $planNames += ('{0} {1}' -f $plan.Level, $plan.Method) }
  Write-MsoaField 'plans' ($planNames -join ', ')
  Write-MsoaField 'score' 'utility gained against the best plan measured here'
  Write-MsoaLine ''
  Write-MsoaLine ('  {0,-12} {1,-10} {2,-12} {3,-12} {4,10} {5,8}' -f 'case', 'objective', 'chosen', 'best', 'bytes', 'regret')
  foreach ($row in $rows) {
    Write-MsoaLine ('  {0,-12} {1,-10} {2,-12} {3,-12} {4,10} {5,8}' -f $row.Case, $row.Goal,
      $row.Chosen, $row.Best, $row.BestBytes, (Format-MsoaBenchNumber -Value $row.Regret))
  }
  Write-MsoaLine ''
  foreach ($goal in @('size', 'speed', 'balanced')) {
    $total = 0
    $exact = 0
    $regret = 0.0
    $over = 0.0
    $worst = 0.0
    foreach ($row in $rows) {
      if ($row.Goal -ne $goal) { continue }
      $total++
      if ($row.Exact) { $exact++ }
      $regret += $row.Regret
      if ($row.Over -gt 0) {
        $over += $row.Over
        if ($row.Over -gt $worst) { $worst = $row.Over }
      }
    }
    if ($total -gt 0) {
      Write-MsoaLine ('  {0,-9} exact {1}/{2}   mean regret {3}   mean size {4}   worst {5}' -f `
          $goal, $exact, $total,
        (Format-MsoaBenchNumber -Value ($regret / $total)),
        (Format-MsoaBenchNumber -Value (100 * $over / $total) -Format '+0.0'),
        (Format-MsoaBenchNumber -Value (100 * $worst) -Format '+0.0'))
    }
  }
  if ($keep) {
    if (-not (Test-Path -LiteralPath $keep)) { New-Item -ItemType Directory -Path $keep -Force | Out-Null }
    Write-MsoaLine ''
    Write-MsoaLine ('  payloads kept in {0}' -f $keep)
    foreach ($item in @(Get-ChildItem -LiteralPath $tmp -Force)) {
      Copy-Item -LiteralPath $item.FullName -Destination $keep -Recurse -Force
    }
  }
  return 0
}
