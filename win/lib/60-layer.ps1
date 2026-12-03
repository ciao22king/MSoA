# MSoA for Windows — per-user compatibility layers.
#
# Windows keeps one compatibility layer string per executable in
#   HKCU\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers
# with the full path as the value name and "~ WIN7RTM" as the data. It is read
# when the process starts, it needs no administrator, and deleting the value
# undoes it completely.
#
# A layer makes the app see an *older* Windows: the shim engine has no way to
# report a newer one. msoa layer records the value, msoa unlayer removes it, and
# msoa run sets __COMPAT_LAYER for one launch without writing anything at all.

$script:MsoaLayerStoreOverride = $env:MSOA_LAYER_STORE

function Get-MsoaLayerRegistryPath {
  return 'Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers'
}

# Read-MsoaLayerStore — the whole layer store as an ordered dictionary.
# MSOA_LAYER_STORE points at a JSON file instead of the registry: that is how
# the test suite exercises this code on a machine that is not Windows.
function Read-MsoaLayerStore {
  $store = [ordered]@{}
  if ($script:MsoaLayerStoreOverride) {
    if (Test-Path -LiteralPath $script:MsoaLayerStoreOverride -PathType Leaf) {
      $text = Read-MsoaTextFile -Path $script:MsoaLayerStoreOverride
      if ($text) {
        try {
          $data = ConvertFrom-Json -InputObject $text
          foreach ($property in $data.PSObject.Properties) {
            $store[$property.Name] = [string]$property.Value
          }
        }
        catch {
          # A corrupt test store reads as empty, like a missing registry key.
        }
      }
    }
    return $store
  }

  if (-not $script:MsoaIsWindows) { return $store }
  $key = $null
  try {
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey((Get-MsoaLayerRegistryPath))
    if (-not $key) { return $store }
    foreach ($name in $key.GetValueNames()) {
      $store[$name] = [string]$key.GetValue($name)
    }
  }
  catch {
    return $store
  }
  finally {
    if ($key) { $key.Dispose() }
  }
  return $store
}

function Save-MsoaLayerStore {
  param($Store)

  if ($script:MsoaLayerStoreOverride) {
    $object = [ordered]@{}
    foreach ($name in $Store.Keys) { $object[$name] = $Store[$name] }
    Write-MsoaTextFile -Path $script:MsoaLayerStoreOverride -Text (ConvertTo-MsoaJson $object)
    return $true
  }

  if (-not $script:MsoaIsWindows) { return $false }
  $key = $null
  try {
    $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey((Get-MsoaLayerRegistryPath))
    if (-not $key) { return $false }
    # The store mirrors the whole key, so a value that is no longer in it has
    # been removed and has to go: writing the remaining values alone would leave
    # the old ones behind.
    $names = @($Store.Keys)
    foreach ($existing in @($key.GetValueNames())) {
      $keep = $false
      foreach ($name in $names) {
        if ($existing -ieq $name) { $keep = $true; break }
      }
      if (-not $keep) { $key.DeleteValue($existing, $false) }
    }
    foreach ($name in $names) {
      $value = $Store[$name]
      if ($value) { $key.SetValue($name, $value, [Microsoft.Win32.RegistryValueKind]::String) }
      else { $key.DeleteValue($name, $false) }
    }
    return $true
  }
  catch {
    return $false
  }
  finally {
    if ($key) { $key.Dispose() }
  }
  return $false
}

# Get-MsoaLayerEntry <path> — the layer value recorded for this executable.
function Get-MsoaLayerEntry {
  param([Parameter(Mandatory = $true)][string]$Path)
  $store = Read-MsoaLayerStore
  foreach ($name in $store.Keys) {
    if ($name -ieq $Path) { return $store[$name] }
  }
  return ''
}

# ConvertTo-MsoaLayerValue <layers> — the registry data for a set of layers.
function ConvertTo-MsoaLayerValue {
  param([string[]]$Layers = @())
  $clean = @()
  foreach ($layer in $Layers) {
    $name = $layer.Trim().ToUpperInvariant()
    if (-not $name) { continue }
    if ($name -notmatch '^[A-Z0-9._-]{2,64}$') {
      Stop-Msoa ("not a layer name: {0}" -f $layer)
    }
    $clean += $name
  }
  if ($clean.Count -eq 0) { return '' }
  return ('~ ' + ($clean -join ' '))
}

# ConvertFrom-MsoaLayerValue — "~ WIN7RTM HIGHDPIAWARE" becomes the layer names.
function ConvertFrom-MsoaLayerValue {
  param([string]$Value = '')
  $text = $Value.Trim()
  if ($text.StartsWith('~')) { $text = $text.Substring(1).Trim() }
  if (-not $text) { return @() }
  return @($text -split '\s+' | Where-Object { $_ })
}

function Set-MsoaLayer {
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [Parameter(Mandatory = $true)][string[]]$Layers
  )
  $value = ConvertTo-MsoaLayerValue $Layers
  if (-not $value) { Stop-Msoa 'set-msoa-layer needs at least one layer' }
  $store = Read-MsoaLayerStore
  $store[$Path] = $value
  if (-not (Save-MsoaLayerStore $store)) {
    Stop-Msoa ('could not record the layer for {0} (the registry store is not writable here)' -f $Path)
  }
  return $value
}

function Remove-MsoaLayer {
  param([Parameter(Mandatory = $true)][string]$Path)
  $store = Read-MsoaLayerStore
  $removed = $false
  $names = @($store.Keys)
  foreach ($name in $names) {
    if ($name -ieq $Path) {
      $store.Remove($name)
      $removed = $true
    }
  }
  if ($removed) {
    [void](Save-MsoaLayerStore $store)
  }
  return $removed
}

function Remove-MsoaAllLayers {
  $store = Read-MsoaLayerStore
  $count = $store.Count
  foreach ($name in @($store.Keys)) { $store.Remove($name) }
  [void](Save-MsoaLayerStore $store)
  return $count
}

# Get-MsoaLayerEntries — every recorded layer, newest name last.
function Get-MsoaLayerEntries {
  $store = Read-MsoaLayerStore
  $rows = New-Object System.Collections.ArrayList
  foreach ($name in $store.Keys) {
    [void]$rows.Add([pscustomobject]@{
          Path   = $name
          Value  = $store[$name]
          Layers = @(ConvertFrom-MsoaLayerValue $store[$name])
        })
  }
  return @($rows)
}
