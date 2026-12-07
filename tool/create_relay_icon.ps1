param(
  [Parameter(Mandatory = $true)][string]$Source,
  [Parameter(Mandatory = $true)][string]$Destination
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$bitmap = [System.Drawing.Bitmap]::FromFile((Resolve-Path $Source))
try {
  $stream = [System.IO.File]::Create($Destination)
  try {
    $icon = [System.Drawing.Icon]::FromHandle($bitmap.GetHicon())
    try { $icon.Save($stream) } finally { $icon.Dispose() }
  } finally { $stream.Dispose() }
} finally {
  $bitmap.Dispose()
}
