# MSoA for Windows — the slice of JSON Schema the suite checks documents with.
#
# data/schemas/msoa-compat-windows.schema.json is the contract between
# `msoa compat --json` and whatever reads it (a wrapper, a support script, a
# bug report). The suite validates the document the command actually prints, so
# a field that changes shape fails a test instead of surprising a reader of the
# schema.
#
# Only the keywords those schemas use are implemented: type (one name or a list
# of names), required, properties, additionalProperties: false, items, const,
# enum and minimum. A hand-written validator that claims more than it checks is
# worse than a small one that says exactly what it covers.
#
# It reads documents and schemas with ConvertFrom-MsoaJson, so it works on the
# PowerShell 2.0 floor as well: an array may arrive as System.Object[] (the JSON
# cmdlets) or as ArrayList (the built-in reader), an object as a hashtable or as
# a PSObject, and an empty array is still an array, not $null. Collections are
# filled into a list the caller owns rather than returned through the pipeline,
# because PowerShell unrolls a returned array and an empty one comes back as
# nothing at all.

# Get-MsoaJsonValueKind — the JSON type of a value, as a schema names it.
function Get-MsoaJsonValueKind {
  param($Value)

  if ($null -eq $Value) { return 'null' }
  if ($Value -is [bool]) { return 'boolean' }
  if ($Value -is [string] -or $Value -is [char]) { return 'string' }
  if ($Value -is [int] -or $Value -is [long] -or $Value -is [int16] -or $Value -is [byte] -or
      $Value -is [sbyte] -or $Value -is [uint16] -or $Value -is [uint32] -or $Value -is [uint64]) {
    return 'integer'
  }
  if ($Value -is [double] -or $Value -is [single] -or $Value -is [decimal]) {
    # JSON Schema counts a number with no fractional part as an integer, and the
    # built-in reader returns every number as a double.
    if ([double]$Value -eq [System.Math]::Floor([double]$Value)) { return 'integer' }
    return 'number'
  }
  if ($Value -is [System.Collections.IDictionary]) { return 'object' }
  if ($Value -is [System.Collections.IList]) { return 'array' }
  if ($Value -is [System.Collections.IEnumerable]) { return 'array' }
  return 'object'
}

# Get-MsoaJsonMember — a property of an object, and whether it was there at all.
# A missing property and a property holding null are different answers, so both
# are reported: `required` cares about the first, `type` about the second.
function Get-MsoaJsonMember {
  param($Value, [string]$Name = '')

  if ($null -eq $Value) { return @{ Found = $false; Value = $null } }
  if ($Value -is [System.Collections.IDictionary]) {
    if ($Value.Contains($Name)) { return @{ Found = $true; Value = $Value[$Name] } }
    return @{ Found = $false; Value = $null }
  }
  $property = $Value.PSObject.Properties[$Name]
  if ($property) { return @{ Found = $true; Value = $property.Value } }
  return @{ Found = $false; Value = $null }
}

# Add-MsoaJsonObjectNames — every property name of an object, into a list.
function Add-MsoaJsonObjectNames {
  param($Value, $Target)

  if ($null -eq $Value -or $null -eq $Target) { return }
  if ($Value -is [System.Collections.IDictionary]) {
    foreach ($key in $Value.Keys) { [void]$Target.Add([string]$key) }
    return
  }
  foreach ($property in $Value.PSObject.Properties) { [void]$Target.Add([string]$property.Name) }
}

# Add-MsoaJsonArrayItems — the items of an array, into a list. A single value
# (a schema may name one type without a list) counts as one item.
function Add-MsoaJsonArrayItems {
  param($Value, $Target)

  if ($null -eq $Value -or $null -eq $Target) { return }
  $kind = Get-MsoaJsonValueKind $Value
  if ($kind -ne 'array') {
    [void]$Target.Add($Value)
    return
  }
  foreach ($item in $Value) { [void]$Target.Add($item) }
}

# Format-MsoaSchemaValue — a value as an error message shows it.
function Format-MsoaSchemaValue {
  param($Value)

  if ($null -eq $Value) { return 'null' }
  if ($Value -is [bool]) {
    if ($Value) { return 'true' }
    return 'false'
  }
  if ($Value -is [string]) { return ("'{0}'" -f $Value) }
  $kind = Get-MsoaJsonValueKind $Value
  if ($kind -eq 'array' -or $kind -eq 'object') { return $kind }
  return ([string]$Value)
}

# Test-MsoaSchemaValueEquals — const and enum compare a value with a literal.
function Test-MsoaSchemaValueEquals {
  param($Actual, $Expected)

  $expectedKind = Get-MsoaJsonValueKind $Expected
  $actualKind = Get-MsoaJsonValueKind $Actual
  if ($expectedKind -eq 'null') { return ($actualKind -eq 'null') }
  if ($expectedKind -eq 'boolean') { return ($actualKind -eq 'boolean' -and [bool]$Actual -eq [bool]$Expected) }
  if ($expectedKind -eq 'string') { return ($actualKind -eq 'string' -and [string]$Actual -ceq [string]$Expected) }
  if ($expectedKind -eq 'integer' -or $expectedKind -eq 'number') {
    if ($actualKind -ne 'integer' -and $actualKind -ne 'number') { return $false }
    return ([double]$Actual -eq [double]$Expected)
  }
  return $false
}

# Test-MsoaSchemaTypeMatch — does a value have the type a schema names?
function Test-MsoaSchemaTypeMatch {
  param($Value, [string]$Type = '')

  $kind = Get-MsoaJsonValueKind $Value
  if ($kind -eq $Type) { return $true }
  if ($Type -eq 'number' -and $kind -eq 'integer') { return $true }
  return $false
}

# Add-MsoaSchemaErrors — check one value against one schema, appending errors.
function Add-MsoaSchemaErrors {
  param($Value, $Schema, [string]$Path = '$', $Errors)

  if ($null -eq $Errors -or $null -eq $Schema) { return }
  $kind = Get-MsoaJsonValueKind $Value

  # type first: when the shape is wrong there is nothing useful to say about the
  # fields inside it.
  $typeSpec = Get-MsoaJsonMember -Value $Schema -Name 'type'
  if ($typeSpec.Found) {
    $typeNames = New-Object System.Collections.ArrayList
    Add-MsoaJsonArrayItems -Value $typeSpec.Value -Target $typeNames
    $matched = $false
    foreach ($name in $typeNames) {
      if (Test-MsoaSchemaTypeMatch -Value $Value -Type ([string]$name)) { $matched = $true; break }
    }
    if (-not $matched) {
      [void]$Errors.Add(('{0}: expected {1}, got {2}.' -f $Path, ($typeNames -join ' or '), $kind))
      return
    }
  }

  $constSpec = Get-MsoaJsonMember -Value $Schema -Name 'const'
  if ($constSpec.Found) {
    if (-not (Test-MsoaSchemaValueEquals -Actual $Value -Expected $constSpec.Value)) {
      [void]$Errors.Add(('{0}: expected {1}, got {2}.' -f $Path, (Format-MsoaSchemaValue $constSpec.Value), (Format-MsoaSchemaValue $Value)))
    }
  }

  $enumSpec = Get-MsoaJsonMember -Value $Schema -Name 'enum'
  if ($enumSpec.Found) {
    $candidates = New-Object System.Collections.ArrayList
    Add-MsoaJsonArrayItems -Value $enumSpec.Value -Target $candidates
    $matched = $false
    $shown = New-Object System.Collections.ArrayList
    foreach ($candidate in $candidates) {
      [void]$shown.Add((Format-MsoaSchemaValue $candidate))
      if (Test-MsoaSchemaValueEquals -Actual $Value -Expected $candidate) { $matched = $true }
    }
    if (-not $matched) {
      [void]$Errors.Add(('{0}: expected one of {1}, got {2}.' -f $Path, ($shown -join ', '), (Format-MsoaSchemaValue $Value)))
    }
  }

  $minimumSpec = Get-MsoaJsonMember -Value $Schema -Name 'minimum'
  if ($minimumSpec.Found -and ($kind -eq 'integer' -or $kind -eq 'number')) {
    if ([double]$Value -lt [double]$minimumSpec.Value) {
      [void]$Errors.Add(('{0}: expected at least {1}, got {2}.' -f $Path, (Format-MsoaSchemaValue $minimumSpec.Value), (Format-MsoaSchemaValue $Value)))
    }
  }

  if ($kind -eq 'object') {
    $propertiesSpec = Get-MsoaJsonMember -Value $Schema -Name 'properties'
    $properties = $null
    if ($propertiesSpec.Found) { $properties = $propertiesSpec.Value }

    $requiredSpec = Get-MsoaJsonMember -Value $Schema -Name 'required'
    if ($requiredSpec.Found) {
      $required = New-Object System.Collections.ArrayList
      Add-MsoaJsonArrayItems -Value $requiredSpec.Value -Target $required
      foreach ($name in $required) {
        $member = Get-MsoaJsonMember -Value $Value -Name ([string]$name)
        if (-not $member.Found) {
          [void]$Errors.Add(('{0}.{1}: required property is missing.' -f $Path, $name))
        }
      }
    }

    $propertyNames = New-Object System.Collections.ArrayList
    if ($properties) { Add-MsoaJsonObjectNames -Value $properties -Target $propertyNames }
    foreach ($name in $propertyNames) {
      $child = Get-MsoaJsonMember -Value $properties -Name $name
      if (-not $child.Found) { continue }
      $member = Get-MsoaJsonMember -Value $Value -Name $name
      if (-not $member.Found) { continue }
      Add-MsoaSchemaErrors -Value $member.Value -Schema $child.Value -Path ('{0}.{1}' -f $Path, $name) -Errors $Errors
    }

    $additionalSpec = Get-MsoaJsonMember -Value $Schema -Name 'additionalProperties'
    if ($additionalSpec.Found -and $additionalSpec.Value -eq $false) {
      $valueNames = New-Object System.Collections.ArrayList
      Add-MsoaJsonObjectNames -Value $Value -Target $valueNames
      foreach ($name in $valueNames) {
        if ($propertyNames -notcontains $name) {
          [void]$Errors.Add(('{0}.{1}: unexpected property (additionalProperties is false).' -f $Path, $name))
        }
      }
    }
  }

  if ($kind -eq 'array') {
    $itemsSpec = Get-MsoaJsonMember -Value $Schema -Name 'items'
    if ($itemsSpec.Found) {
      $items = New-Object System.Collections.ArrayList
      Add-MsoaJsonArrayItems -Value $Value -Target $items
      $index = 0
      foreach ($item in $items) {
        Add-MsoaSchemaErrors -Value $item -Schema $itemsSpec.Value -Path ('{0}[{1}]' -f $Path, $index) -Errors $Errors
        $index = $index + 1
      }
    }
  }
}

# Test-MsoaJsonAgainstSchema <value> <schema> [path] — the errors, and nothing
# when the document is valid. The result is an array even when it is empty, so
# a caller can count it or join it without guessing.
function Test-MsoaJsonAgainstSchema {
  param($Value, $Schema, [string]$Path = '$')

  $errors = New-Object System.Collections.ArrayList
  if ($null -eq $Schema) {
    [void]$errors.Add(('{0}: there is no schema to check against.' -f $Path))
  }
  else {
    Add-MsoaSchemaErrors -Value $Value -Schema $Schema -Path $Path -Errors $errors
  }
  $result = @()
  foreach ($message in $errors) { $result += [string]$message }
  return , $result
}
