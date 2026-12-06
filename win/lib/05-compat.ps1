# MSoA for Windows — the PowerShell 2.0 compatibility layer.
#
# The port has to run on the Windows PowerShell a machine actually has:
#
#   Windows XP SP3   PowerShell 2.0 (installed by hand; XP ships none)
#   Windows Vista    PowerShell 1.0/2.0, 2.0 once WMF is applied
#   Windows 7        PowerShell 2.0 out of the box, 5.1 with WMF 5.1
#   Windows 8        PowerShell 3.0
#   Windows 8.1      PowerShell 4.0
#   Windows 10 / 11  PowerShell 5.1, and 7 when it is installed
#
# PowerShell 2.0 has neither of the type accelerators the rest of the code would
# like ([ordered], [pscustomobject]), neither JSON cmdlet (ConvertTo-Json and
# ConvertFrom-Json arrived in 3.0), no Invoke-WebRequest and no Get-CimInstance.
# And Windows XP cannot load System.IO.Compression.ZipFile at all: that assembly
# is .NET 4.5, and XP stops at .NET 4.0.
#
# So this file carries the four backends, written in syntax both 2.0 and 7
# accept, and chooses one at call time:
#
#   JSON      the cmdlets, or the reader/writer below
#   HTTP      Invoke-WebRequest, or System.Net.WebRequest
#   archives  System.IO.Compression.ZipFile, or the zip support Explorer ships
#             (Shell.Application), which is what a package is read with on XP
#   hardware  Get-CimInstance, or Get-WmiObject
#
# MSOA_LEGACY_COMPAT=1, MSOA_LEGACY_HTTP=1 and MSOA_LEGACY_ARCHIVE=1 force a
# fallback on a modern host, which is how the suite exercises them.

# ---------------------------------------------------------------------------
# which backends this host has
# ---------------------------------------------------------------------------

function Test-MsoaEnvFlag {
  param([string]$Name = '')
  if (-not $Name) { return $false }
  $value = [System.Environment]::GetEnvironmentVariable($Name)
  if ($value -eq '1' -or $value -eq 'true' -or $value -eq 'yes') { return $true }
  return $false
}

function Test-MsoaLegacyJson {
  if (Test-MsoaEnvFlag 'MSOA_LEGACY_COMPAT') { return $true }
  return ($PSVersionTable.PSVersion.Major -lt 3)
}

function Test-MsoaLegacyHttp {
  if (Test-MsoaEnvFlag 'MSOA_LEGACY_HTTP') { return $true }
  if (Test-MsoaEnvFlag 'MSOA_LEGACY_COMPAT') { return $true }
  return ($PSVersionTable.PSVersion.Major -lt 3)
}

# Get-MsoaJsonBackend — "cmdlet" or "builtin", for doctor and the suite.
function Get-MsoaJsonBackend {
  if (Test-MsoaLegacyJson) { return 'builtin' }
  return 'cmdlet'
}

# Get-MsoaHttpBackend — "invoke-webrequest" or "webrequest".
function Get-MsoaHttpBackend {
  if (Test-MsoaLegacyHttp) { return 'webrequest' }
  return 'invoke-webrequest'
}

# ---------------------------------------------------------------------------
# JSON: writing
# ---------------------------------------------------------------------------

# ConvertTo-MsoaJson — the one JSON writer every command uses.
function ConvertTo-MsoaJson {
  param($Value, [switch]$Compress)

  if (-not (Test-MsoaLegacyJson)) {
    if ($Compress) { return (ConvertTo-Json -InputObject $Value -Depth 12 -Compress) }
    return (ConvertTo-Json -InputObject $Value -Depth 12)
  }

  $builder = New-Object System.Text.StringBuilder
  Write-MsoaJsonValue -Builder $builder -Value $Value -Indent 0 -Pretty (-not [bool]$Compress)
  return $builder.ToString()
}

function Write-MsoaJsonValue {
  param($Builder, $Value, [int]$Indent = 0, [bool]$Pretty = $false)

  if ($null -eq $Value) {
    [void]$Builder.Append('null')
    return
  }

  if ($Value -is [bool]) {
    if ($Value) { [void]$Builder.Append('true') } else { [void]$Builder.Append('false') }
    return
  }

  if ($Value -is [string] -or $Value -is [char]) {
    [void]$Builder.Append((ConvertTo-MsoaJsonString ([string]$Value)))
    return
  }

  if ($Value -is [datetime]) {
    [void]$Builder.Append((ConvertTo-MsoaJsonString ($Value.ToString('yyyy-MM-ddTHH:mm:ss'))))
    return
  }

  if ($Value.GetType().IsEnum) {
    [void]$Builder.Append(([int]$Value).ToString([System.Globalization.CultureInfo]::InvariantCulture))
    return
  }

  if ($Value -is [int] -or $Value -is [long] -or $Value -is [int16] -or $Value -is [byte] -or
      $Value -is [uint32] -or $Value -is [uint64] -or $Value -is [double] -or
      $Value -is [single] -or $Value -is [decimal]) {
    if ($Value -is [double] -or $Value -is [single]) {
      if ([double]::IsNaN([double]$Value) -or [double]::IsInfinity([double]$Value)) {
        [void]$Builder.Append('null')
        return
      }
    }
    [void]$Builder.Append($Value.ToString([System.Globalization.CultureInfo]::InvariantCulture))
    return
  }

  if ($Value -is [System.Collections.IDictionary]) {
    Write-MsoaJsonDictionary -Builder $Builder -Dictionary $Value -Indent $Indent -Pretty $Pretty
    return
  }

  if ($Value -is [System.Collections.IEnumerable]) {
    $items = @($Value)
    if ($items.Count -eq 0) {
      [void]$Builder.Append('[]')
      return
    }
    [void]$Builder.Append('[')
    $first = $true
    foreach ($item in $items) {
      if (-not $first) { [void]$Builder.Append(',') }
      $first = $false
      if ($Pretty) {
        [void]$Builder.Append("`n")
        [void]$Builder.Append((' ' * (($Indent + 1) * 2)))
      }
      Write-MsoaJsonValue -Builder $Builder -Value $item -Indent ($Indent + 1) -Pretty $Pretty
    }
    if ($Pretty) {
      [void]$Builder.Append("`n")
      [void]$Builder.Append((' ' * ($Indent * 2)))
    }
    [void]$Builder.Append(']')
    return
  }

  # A plain object with NoteProperties, the shape New-Object PSObject produces
  # on PowerShell 2.0 where [pscustomobject] does not exist.
  $properties = @($Value.PSObject.Properties)
  if ($properties.Count -gt 0) {
    [void]$Builder.Append('{')
    $first = $true
    foreach ($property in $properties) {
      if ($property.MemberType -ne 'NoteProperty' -and $property.MemberType -ne 'Property') { continue }
      if (-not $first) { [void]$Builder.Append(',') }
      $first = $false
      if ($Pretty) {
        [void]$Builder.Append("`n")
        [void]$Builder.Append((' ' * (($Indent + 1) * 2)))
      }
      [void]$Builder.Append((ConvertTo-MsoaJsonString ([string]$property.Name)))
      [void]$Builder.Append(':')
      if ($Pretty) { [void]$Builder.Append(' ') }
      Write-MsoaJsonValue -Builder $Builder -Value $property.Value -Indent ($Indent + 1) -Pretty $Pretty
    }
    if ($Pretty) {
      [void]$Builder.Append("`n")
      [void]$Builder.Append((' ' * ($Indent * 2)))
    }
    [void]$Builder.Append('}')
    return
  }

  [void]$Builder.Append((ConvertTo-MsoaJsonString ([string]$Value)))
}

function Write-MsoaJsonDictionary {
  param($Builder, $Dictionary, [int]$Indent = 0, [bool]$Pretty = $false)

  $keys = @($Dictionary.Keys)
  if ($keys.Count -eq 0) {
    [void]$Builder.Append('{}')
    return
  }
  [void]$Builder.Append('{')
  $first = $true
  foreach ($key in $keys) {
    if (-not $first) { [void]$Builder.Append(',') }
    $first = $false
    if ($Pretty) {
      [void]$Builder.Append("`n")
      [void]$Builder.Append((' ' * (($Indent + 1) * 2)))
    }
    [void]$Builder.Append((ConvertTo-MsoaJsonString ([string]$key)))
    [void]$Builder.Append(':')
    if ($Pretty) { [void]$Builder.Append(' ') }
    Write-MsoaJsonValue -Builder $Builder -Value $Dictionary[$key] -Indent ($Indent + 1) -Pretty $Pretty
  }
  if ($Pretty) {
    [void]$Builder.Append("`n")
    [void]$Builder.Append((' ' * ($Indent * 2)))
  }
  [void]$Builder.Append('}')
}

function ConvertTo-MsoaJsonString {
  param([string]$Text = '')

  $builder = New-Object System.Text.StringBuilder
  [void]$builder.Append('"')
  for ($index = 0; $index -lt $Text.Length; $index++) {
    $code = [int]$Text[$index]
    if ($code -eq 34) { [void]$builder.Append('\"') }
    elseif ($code -eq 92) { [void]$builder.Append('\\') }
    elseif ($code -eq 8) { [void]$builder.Append('\b') }
    elseif ($code -eq 12) { [void]$builder.Append('\f') }
    elseif ($code -eq 10) { [void]$builder.Append('\n') }
    elseif ($code -eq 13) { [void]$builder.Append('\r') }
    elseif ($code -eq 9) { [void]$builder.Append('\t') }
    elseif ($code -lt 32 -or $code -gt 126) { [void]$builder.Append('\u' + $code.ToString('x4')) }
    else { [void]$builder.Append([string]$Text[$index]) }
  }
  [void]$builder.Append('"')
  return $builder.ToString()
}

# ---------------------------------------------------------------------------
# JSON: reading
# ---------------------------------------------------------------------------

# ConvertFrom-MsoaJson — the one JSON reader every command uses. Throws when the
# text is not JSON, exactly like ConvertFrom-Json does.
function ConvertFrom-MsoaJson {
  param([string]$Text = '')

  if (-not (Test-MsoaLegacyJson)) {
    return (ConvertFrom-Json -InputObject $Text)
  }
  return (ConvertFrom-MsoaJsonText -Text $Text)
}

function ConvertFrom-MsoaJsonText {
  param([string]$Text = '')

  if (-not $Text) { return $null }
  $script:MsoaJsonText = $Text
  $script:MsoaJsonPos = 0
  Skip-MsoaJsonSpace
  $value = Read-MsoaJsonValue
  Skip-MsoaJsonSpace
  if ($script:MsoaJsonPos -lt $script:MsoaJsonText.Length) {
    throw ('invalid JSON at position {0}: trailing content' -f $script:MsoaJsonPos)
  }
  return $value
}

function Skip-MsoaJsonSpace {
  while ($script:MsoaJsonPos -lt $script:MsoaJsonText.Length) {
    $code = [int]$script:MsoaJsonText[$script:MsoaJsonPos]
    if ($code -eq 32 -or $code -eq 9 -or $code -eq 10 -or $code -eq 13) {
      $script:MsoaJsonPos++
    }
    else {
      break
    }
  }
}

function Read-MsoaJsonValue {
  Skip-MsoaJsonSpace
  if ($script:MsoaJsonPos -ge $script:MsoaJsonText.Length) {
    throw 'invalid JSON: the document ends before a value'
  }
  $code = [int]$script:MsoaJsonText[$script:MsoaJsonPos]
  if ($code -eq 123) { return (Read-MsoaJsonObject) }
  if ($code -eq 91) { return , (Read-MsoaJsonArray) }
  if ($code -eq 34) { return (Read-MsoaJsonString) }
  if ($code -eq 116) { Read-MsoaJsonLiteral 'true'; return $true }
  if ($code -eq 102) { Read-MsoaJsonLiteral 'false'; return $false }
  if ($code -eq 110) { Read-MsoaJsonLiteral 'null'; return $null }
  return (Read-MsoaJsonNumber)
}

function Read-MsoaJsonLiteral {
  param([string]$Literal = '')
  $text = $script:MsoaJsonText
  $start = $script:MsoaJsonPos
  if ($start + $Literal.Length -gt $text.Length) {
    throw 'invalid JSON: the document ends inside a literal'
  }
  $found = $text.Substring($start, $Literal.Length)
  if ($found -ne $Literal) {
    throw ('invalid JSON at position {0}: expected {1}' -f $start, $Literal)
  }
  $script:MsoaJsonPos = $start + $Literal.Length
}

function Read-MsoaJsonString {
  $text = $script:MsoaJsonText
  if ([int]$text[$script:MsoaJsonPos] -ne 34) {
    throw ('invalid JSON at position {0}: expected a string' -f $script:MsoaJsonPos)
  }
  $script:MsoaJsonPos++
  $builder = New-Object System.Text.StringBuilder
  while ($script:MsoaJsonPos -lt $text.Length) {
    $code = [int]$text[$script:MsoaJsonPos]
    $script:MsoaJsonPos++
    if ($code -eq 34) { return $builder.ToString() }
    if ($code -ne 92) {
      [void]$builder.Append([char]$code)
      continue
    }
    if ($script:MsoaJsonPos -ge $text.Length) { throw 'invalid JSON: a string ends after a backslash' }
    $escape = $text[$script:MsoaJsonPos]
    $script:MsoaJsonPos++
    if ($escape -eq '"') { [void]$builder.Append('"') }
    elseif ($escape -eq '\') { [void]$builder.Append('\') }
    elseif ($escape -eq '/') { [void]$builder.Append('/') }
    elseif ($escape -eq 'b') { [void]$builder.Append([char]8) }
    elseif ($escape -eq 'f') { [void]$builder.Append([char]12) }
    elseif ($escape -eq 'n') { [void]$builder.Append([char]10) }
    elseif ($escape -eq 'r') { [void]$builder.Append([char]13) }
    elseif ($escape -eq 't') { [void]$builder.Append([char]9) }
    elseif ($escape -eq 'u') {
      if ($script:MsoaJsonPos + 4 -gt $text.Length) { throw 'invalid JSON: a \u escape is too short' }
      $hex = $text.Substring($script:MsoaJsonPos, 4)
      $script:MsoaJsonPos += 4
      [void]$builder.Append([char][Convert]::ToInt32($hex, 16))
    }
    else {
      [void]$builder.Append($escape)
    }
  }
  throw 'invalid JSON: a string is never closed'
}

function Read-MsoaJsonNumber {
  $text = $script:MsoaJsonText
  $start = $script:MsoaJsonPos
  while ($script:MsoaJsonPos -lt $text.Length) {
    $code = [int]$text[$script:MsoaJsonPos]
    $isDigit = ($code -ge 48 -and $code -le 57)
    if ($isDigit -or $code -eq 45 -or $code -eq 43 -or $code -eq 46 -or $code -eq 101 -or $code -eq 69) {
      $script:MsoaJsonPos++
    }
    else {
      break
    }
  }
  $token = $text.Substring($start, $script:MsoaJsonPos - $start)
  if (-not $token) { throw ('invalid JSON at position {0}: expected a value' -f $start) }
  if ($token -match '^-?[0-9]+$') {
    $number = 0
    if ([int]::TryParse($token, [ref]$number)) { return $number }
  }
  return [double]::Parse($token, [System.Globalization.CultureInfo]::InvariantCulture)
}

function Read-MsoaJsonObject {
  $map = @{}
  $text = $script:MsoaJsonText
  $script:MsoaJsonPos++
  Skip-MsoaJsonSpace
  if ($script:MsoaJsonPos -ge $text.Length) { throw 'invalid JSON: an object is never closed' }
  if ([int]$text[$script:MsoaJsonPos] -eq 125) {
    $script:MsoaJsonPos++
    return $map
  }
  while ($true) {
    Skip-MsoaJsonSpace
    $name = Read-MsoaJsonString
    Skip-MsoaJsonSpace
    if ($script:MsoaJsonPos -ge $text.Length -or [int]$text[$script:MsoaJsonPos] -ne 58) {
      throw ('invalid JSON at position {0}: expected a colon' -f $script:MsoaJsonPos)
    }
    $script:MsoaJsonPos++
    $map[$name] = (Read-MsoaJsonValue)
    Skip-MsoaJsonSpace
    if ($script:MsoaJsonPos -ge $text.Length) { throw 'invalid JSON: an object is never closed' }
    $code = [int]$text[$script:MsoaJsonPos]
    $script:MsoaJsonPos++
    if ($code -eq 125) { break }
    if ($code -ne 44) { throw ('invalid JSON at position {0}: expected a comma or a closing brace' -f ($script:MsoaJsonPos - 1)) }
  }
  return $map
}

function Read-MsoaJsonArray {
  $items = New-Object System.Collections.ArrayList
  $text = $script:MsoaJsonText
  $script:MsoaJsonPos++
  Skip-MsoaJsonSpace
  if ($script:MsoaJsonPos -ge $text.Length) { throw 'invalid JSON: an array is never closed' }
  if ([int]$text[$script:MsoaJsonPos] -eq 93) {
    $script:MsoaJsonPos++
    return , $items
  }
  while ($true) {
    [void]$items.Add((Read-MsoaJsonValue))
    Skip-MsoaJsonSpace
    if ($script:MsoaJsonPos -ge $text.Length) { throw 'invalid JSON: an array is never closed' }
    $code = [int]$text[$script:MsoaJsonPos]
    $script:MsoaJsonPos++
    if ($code -eq 93) { break }
    if ($code -ne 44) { throw ('invalid JSON at position {0}: expected a comma or a closing bracket' -f ($script:MsoaJsonPos - 1)) }
  }
  return , $items
}

# Get-MsoaJsonKeys / Get-MsoaJsonProperty — one way to read a parsed document
# whether it came from ConvertFrom-Json (an object with properties) or from the
# reader above (a hashtable).
function Get-MsoaJsonKeys {
  param($Data)

  if (-not $Data) { return @() }
  if ($Data -is [System.Collections.IDictionary]) {
    $keys = New-Object System.Collections.ArrayList
    foreach ($key in $Data.Keys) { [void]$keys.Add([string]$key) }
    return @($keys)
  }
  $names = New-Object System.Collections.ArrayList
  foreach ($property in $Data.PSObject.Properties) {
    if ($property.MemberType -eq 'NoteProperty' -or $property.MemberType -eq 'Property') {
      [void]$names.Add([string]$property.Name)
    }
  }
  return @($names)
}

function Get-MsoaJsonProperty {
  param($Data, [string]$Name = '')

  if (-not $Data -or -not $Name) { return $null }
  if ($Data -is [System.Collections.IDictionary]) {
    foreach ($key in $Data.Keys) {
      if ([string]$key -ieq $Name) { return $Data[$key] }
    }
    return $null
  }
  $property = $Data.PSObject.Properties[$Name]
  if ($property) { return $property.Value }
  return $null
}

# ---------------------------------------------------------------------------
# HTTP
# ---------------------------------------------------------------------------

# Set-MsoaTlsPolicy — GitHub and jsDelivr only speak TLS 1.2 or newer. .NET 4.5
# has it; the .NET 2.0/3.5 an XP machine can carry does not, so this is best
# effort and a handshake failure is reported as the network error it is.
function Set-MsoaTlsPolicy {
  try {
    $type = [System.Net.SecurityProtocolType]
    $names = [Enum]::GetNames($type)
    $wanted = New-Object System.Collections.ArrayList
    if ($names -contains 'Tls12') { [void]$wanted.Add('Tls12') }
    if ($names -contains 'Tls11') { [void]$wanted.Add('Tls11') }
    if ($names -contains 'Tls') { [void]$wanted.Add('Tls') }
    if ($wanted.Count -gt 0) {
      [System.Net.ServicePointManager]::SecurityProtocol = [Enum]::Parse($type, ($wanted -join ', '))
    }
  }
  catch {
    # An older framework keeps its own default; the request may still work.
  }
}

# Invoke-MsoaHttpRequest — one request, whichever HTTP client this host has.
# Returns a hashtable with StatusCode (0 when no response arrived), Body, ETag,
# Seconds and Error.
function Invoke-MsoaHttpRequest {
  param(
    [Parameter(Mandatory = $true)][string]$Uri,
    [string]$OutFile = '',
    [hashtable]$Headers = @{},
    [int]$TimeoutSec = 30,
    [string]$UserAgent = ''
  )

  if (Test-MsoaLegacyHttp) {
    return (Invoke-MsoaHttpRequestLegacy -Uri $Uri -OutFile $OutFile -Headers $Headers `
        -TimeoutSec $TimeoutSec -UserAgent $UserAgent)
  }

  $watch = [System.Diagnostics.Stopwatch]::StartNew()
  $result = @{
    StatusCode = 0
    Body       = $null
    ETag       = $null
    Seconds    = 0
    Error      = $null
  }

  $request = @{
    Uri                = $Uri
    TimeoutSec         = $TimeoutSec
    MaximumRedirection = 5
    ErrorAction        = 'Stop'
  }
  if ($PSVersionTable.PSVersion.Major -lt 6) { $request['UseBasicParsing'] = $true }
  if ($UserAgent) { $request['UserAgent'] = $UserAgent }
  if ($Headers -and $Headers.Count -gt 0) { $request['Headers'] = $Headers }
  if ($OutFile) {
    $request['OutFile'] = $OutFile
    # Invoke-WebRequest answers with nothing once it writes a file, unless it is
    # asked to pass the response through; -PassThru exists from PowerShell 6 on.
    if ($PSVersionTable.PSVersion.Major -ge 6) { $request['PassThru'] = $true }
  }

  try {
    $response = Invoke-WebRequest @request
    if ($response -and $response.StatusCode) { $result.StatusCode = [int]$response.StatusCode }
    elseif ($OutFile -and (Test-Path -LiteralPath $OutFile)) { $result.StatusCode = 200 }
    if (-not $OutFile -and $response) { $result.Body = [string]$response.Content }
    if ($response) { $result.ETag = Get-MsoaHeaderValue -Headers $response.Headers -Name 'ETag' }
  }
  catch {
    $status = 0
    try {
      if ($_.Exception.Response -and $_.Exception.Response.StatusCode) {
        $status = [int]$_.Exception.Response.StatusCode
      }
    }
    catch {
      $status = 0
    }
    $result.StatusCode = $status
    if ($status -eq 0) { $result.Error = $_.Exception.Message }
  }
  finally {
    $watch.Stop()
    $result.Seconds = [Math]::Round($watch.Elapsed.TotalSeconds, 3)
  }
  return $result
}

# Invoke-MsoaHttpRequestLegacy — System.Net.WebRequest, which every .NET this
# port can meet has, from the 2.0 on Windows XP to the one PowerShell 7 uses.
function Invoke-MsoaHttpRequestLegacy {
  param(
    [Parameter(Mandatory = $true)][string]$Uri,
    [string]$OutFile = '',
    [hashtable]$Headers = @{},
    [int]$TimeoutSec = 30,
    [string]$UserAgent = ''
  )

  $watch = [System.Diagnostics.Stopwatch]::StartNew()
  $result = @{
    StatusCode = 0
    Body       = $null
    ETag       = $null
    Seconds    = 0
    Error      = $null
  }

  $response = $null
  $stream = $null
  $file = $null
  try {
    Set-MsoaTlsPolicy
    $request = [System.Net.WebRequest]::Create($Uri)
    $request.Method = 'GET'
    $request.Timeout = $TimeoutSec * 1000
    $request.ReadWriteTimeout = $TimeoutSec * 1000
    $request.AllowAutoRedirect = $true
    $request.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate
    if ($UserAgent) { $request.UserAgent = $UserAgent }
    foreach ($key in $Headers.Keys) {
      $name = [string]$key
      $value = [string]$Headers[$key]
      if ($name -ieq 'Accept') { $request.Accept = $value; continue }
      if ($name -ieq 'User-Agent') { $request.UserAgent = $value; continue }
      $request.Headers[$name] = $value
    }

    $response = $request.GetResponse()
    $result.StatusCode = [int]$response.StatusCode
    $result.ETag = [string]$response.Headers['ETag']
    $stream = $response.GetResponseStream()

    if ($OutFile) {
      $file = [System.IO.File]::Create($OutFile)
      $buffer = New-Object byte[] 8192
      while (($read = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
        $file.Write($buffer, 0, $read)
      }
    }
    else {
      $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
      $result.Body = $reader.ReadToEnd()
      $reader.Dispose()
    }
  }
  catch {
    $status = 0
    try {
      $failed = $_.Exception.Response
      if ($failed -and $failed.StatusCode) { $status = [int]$failed.StatusCode }
    }
    catch {
      $status = 0
    }
    $result.StatusCode = $status
    if ($status -eq 0) { $result.Error = $_.Exception.Message }
    elseif ($status -eq 304) {
      $result.Error = $null
    }
  }
  finally {
    if ($file) { try { $file.Dispose() } catch { } }
    if ($stream) { try { $stream.Dispose() } catch { } }
    if ($response) { try { $response.Close() } catch { } }
    $watch.Stop()
    $result.Seconds = [Math]::Round($watch.Elapsed.TotalSeconds, 3)
  }
  return $result
}

# Get-MsoaHeaderValue — a header from PowerShell's own header collection.
function Get-MsoaHeaderValue {
  param($Headers, [string]$Name = '')
  if (-not $Headers -or -not $Name) { return $null }
  if ($Headers.PSObject.Methods['TryGetValues']) {
    $values = $null
    if ($Headers.TryGetValues($Name, [ref]$values)) {
      $list = @($values)
      if ($list.Count -gt 0) { return [string]$list[0] }
    }
    return $null
  }
  if ($Headers -is [System.Collections.IDictionary]) {
    foreach ($key in $Headers.Keys) {
      if ($key -ieq $Name) {
        $value = $Headers[$key]
        if ($value -is [array]) { return [string]$value[0] }
        return [string]$value
      }
    }
  }
  foreach ($property in $Headers.PSObject.Properties) {
    if ($property.Name -ieq $Name) {
      $value = $property.Value
      if ($value -is [array]) { return [string]$value[0] }
      return [string]$value
    }
  }
  return $null
}

# ---------------------------------------------------------------------------
# archives
# ---------------------------------------------------------------------------

$script:MsoaArchiveBackend = ''

# Get-MsoaArchiveBackend — "zipfile" (managed, .NET 4.5), "shell" (the zip
# support Explorer ships, which is the Windows XP answer) or "none".
function Get-MsoaArchiveBackend {
  if ($script:MsoaArchiveBackend) { return $script:MsoaArchiveBackend }

  $script:MsoaArchiveBackend = 'none'
  if (-not (Test-MsoaEnvFlag 'MSOA_LEGACY_ARCHIVE')) {
    try {
      # .NET Framework splits these: ZipArchiveMode lives in System.IO.Compression,
      # ZipFile in System.IO.Compression.FileSystem. Both must be loaded or
      # Windows PowerShell 5.1 cannot name ZipArchiveMode even though ZipFile works.
      if (-not ('System.IO.Compression.ZipArchiveMode' -as [type])) {
        Add-Type -AssemblyName 'System.IO.Compression' -ErrorAction Stop
      }
      if (-not ('System.IO.Compression.ZipFile' -as [type])) {
        Add-Type -AssemblyName 'System.IO.Compression.FileSystem' -ErrorAction Stop
      }
    }
    catch {
      # .NET 4.0 and older have no ZipFile: Windows XP is in this case.
    }
    if ('System.IO.Compression.ZipFile' -as [type]) { $script:MsoaArchiveBackend = 'zipfile' }
  }

  if ($script:MsoaArchiveBackend -eq 'none' -and $script:MsoaIsWindows) {
    try {
      $shell = New-Object -ComObject Shell.Application
      if ($shell) { $script:MsoaArchiveBackend = 'shell' }
      try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell) } catch { }
    }
    catch {
      $script:MsoaArchiveBackend = 'none'
    }
  }
  return $script:MsoaArchiveBackend
}

function Reset-MsoaArchiveBackend {
  $script:MsoaArchiveBackend = ''
}

# Read-MsoaArchiveEntryText — one entry from a zip as text, or $null.
function Read-MsoaArchiveEntryText {
  param([string]$Path, [string]$Entry)

  $backend = Get-MsoaArchiveBackend
  if ($backend -eq 'zipfile') {
    $archive = $null
    try {
      $archive = [System.IO.Compression.ZipFile]::OpenRead($Path)
      foreach ($item in $archive.Entries) {
        if ($item.FullName -ine $Entry) { continue }
        $stream = $item.Open()
        $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
        $text = $reader.ReadToEnd()
        $reader.Dispose()
        $stream.Dispose()
        return $text
      }
    }
    catch {
      return $null
    }
    finally {
      if ($archive) { $archive.Dispose() }
    }
    return $null
  }

  if ($backend -eq 'shell') {
    $temporary = ''
    try {
      $temporary = New-MsoaTempDir
      Expand-MsoaArchiveWithShell -Path $Path -Destination $temporary
      $file = Join-Path $temporary ($Entry -replace '/', '\')
      if (Test-Path -LiteralPath $file -PathType Leaf) {
        return [System.IO.File]::ReadAllText($file)
      }
    }
    catch {
      return $null
    }
    finally {
      if ($temporary -and (Test-Path -LiteralPath $temporary)) {
        Remove-Item -LiteralPath $temporary -Recurse -Force -ErrorAction SilentlyContinue
      }
    }
    return $null
  }

  return $null
}

# Expand-MsoaArchiveFile — unpack a zip. SkipPattern drops the entries a
# translation invalidates (the signature and the block map).
function Expand-MsoaArchiveFile {
  param(
    [string]$Path,
    [string]$Destination,
    [string]$SkipPattern = ''
  )

  $backend = Get-MsoaArchiveBackend
  if ($backend -eq 'zipfile') {
    $separator = [System.IO.Path]::DirectorySeparatorChar
    $archive = [System.IO.Compression.ZipFile]::OpenRead($Path)
    try {
      foreach ($entry in $archive.Entries) {
        if ($entry.FullName.EndsWith('/')) { continue }
        if ($SkipPattern -and $entry.FullName -match $SkipPattern) { continue }
        $relative = $entry.FullName -replace '/', [regex]::Escape([string]$separator)
        $target = Join-Path $Destination $relative
        $parent = Split-Path -Parent $target
        if ($parent -and -not (Test-Path -LiteralPath $parent)) {
          New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
      }
    }
    finally {
      $archive.Dispose()
    }
    return
  }

  if ($backend -eq 'shell') {
    Expand-MsoaArchiveWithShell -Path $Path -Destination $Destination
    if ($SkipPattern) {
      $prefix = $Destination.TrimEnd('\', '/')
      foreach ($item in (Get-ChildItem -LiteralPath $Destination -Recurse -Force)) {
        if ($item.PSIsContainer) { continue }
        $relative = $item.FullName.Substring($prefix.Length) -replace '\\', '/'
        if ($relative.TrimStart('/') -match $SkipPattern) {
          Remove-Item -LiteralPath $item.FullName -Force -ErrorAction SilentlyContinue
        }
      }
    }
    return
  }

  Stop-Msoa 'cannot read a package here: no zip support (.NET 4.5 has System.IO.Compression, and Windows XP/Explorer has its own; a non-Windows host has neither)'
}

# Expand-MsoaArchiveWithShell — the Windows XP path: Explorer's zip folder.
#
# Explorer's zip support is registered for the .zip extension, so a package is
# copied to a temporary .zip first: Explorer would otherwise hand the caller the
# folder the .msix sits in and extract nothing. CopyHere returns before the copy
# is finished, so the loop watches the destination instead of trusting the call.
function Expand-MsoaArchiveWithShell {
  param([string]$Path, [string]$Destination)

  if (-not (Test-Path -LiteralPath $Destination)) {
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
  }

  $archive = $Path
  $temporary = ''
  if ([System.IO.Path]::GetExtension($Path) -ine '.zip') {
    $temporary = Join-Path ([System.IO.Path]::GetTempPath()) ('msoa-zip-' + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.zip')
    [System.IO.File]::Copy($Path, $temporary, $true)
    $archive = $temporary
  }

  $shell = New-Object -ComObject Shell.Application
  $folder = $null
  $target = $null
  try {
    $folder = $shell.NameSpace($archive)
    if (-not $folder) { throw ('Windows cannot open {0} as a zip archive' -f $Path) }
    $target = $shell.NameSpace($Destination)
    if (-not $target) { throw ('cannot open {0} for writing' -f $Destination) }
    $expected = @($folder.Items()).Count
    # 532 = 4 (no progress dialog) + 16 (yes to all) + 512 (create a folder
    # without asking), so a headless session never waits on a dialog.
    $target.CopyHere($folder.Items(), 532)
    $deadline = (Get-Date).AddSeconds(120)
    $lastCount = -1
    $stableSince = Get-Date
    while ((Get-Date) -lt $deadline) {
      $copied = @(Get-ChildItem -LiteralPath $Destination -Recurse -Force -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer }).Count
      if ($copied -ge $expected -and $copied -gt 0) { break }
      if ($copied -ne $lastCount) {
        $lastCount = $copied
        $stableSince = Get-Date
      }
      elseif ($copied -gt 0 -and ((Get-Date) - $stableSince).TotalSeconds -ge 4) {
        break
      }
      Start-Sleep -Milliseconds 250
    }
    if (-not (Test-Path -LiteralPath $Destination)) { throw ('{0} was not created' -f $Destination) }
  }
  finally {
    if ($target) { try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($target) } catch { } }
    if ($folder) { try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($folder) } catch { } }
    try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell) } catch { }
    if ($temporary -and (Test-Path -LiteralPath $temporary)) {
      Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
    }
  }
}

# ---------------------------------------------------------------------------
# hardware
# ---------------------------------------------------------------------------

# Get-MsoaWmiObject — one instance of a WMI class, through CIM where it exists
# and through Get-WmiObject on PowerShell 2.0, which has no Get-CimInstance.
function Get-MsoaWmiObject {
  param([Parameter(Mandatory = $true)][string]$ClassName)

  $cim = Get-Command -Name 'Get-CimInstance' -ErrorAction SilentlyContinue
  if ($cim) {
    return (Get-CimInstance -ClassName $ClassName -ErrorAction Stop | Select-Object -First 1)
  }
  return (Get-WmiObject -Class $ClassName -ErrorAction Stop | Select-Object -First 1)
}
