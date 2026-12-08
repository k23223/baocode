param(
  [Parameter(Mandatory = $true)][string]$Source,
  [Parameter(Mandatory = $true)][string]$Destination
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$bitmap = [System.Drawing.Bitmap]::FromFile((Resolve-Path $Source))
try {
  # Store full RGBA PNG frames: Explorer can select a native size without
  # converting a GDI icon handle and losing the source alpha channel.
  $sizes = @(16, 24, 32, 48, 64, 128, 256)
  $frames = [System.Collections.Generic.List[byte[]]]::new()
  foreach ($size in $sizes) {
    $frame = [System.Drawing.Bitmap]::new($size, $size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $png = [System.IO.MemoryStream]::new()
    try {
      $graphics = [System.Drawing.Graphics]::FromImage($frame)
      try {
        $graphics.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.DrawImage($bitmap, [System.Drawing.Rectangle]::new(0, 0, $size, $size))
      } finally { $graphics.Dispose() }
      $frame.Save($png, [System.Drawing.Imaging.ImageFormat]::Png)
      $frames.Add($png.ToArray())
    } finally { $png.Dispose(); $frame.Dispose() }
  }
  $writer = [System.IO.BinaryWriter]::new([System.IO.File]::Create($Destination))
  try {
    $writer.Write([uint16]0); $writer.Write([uint16]1); $writer.Write([uint16]$sizes.Count)
    $offset = 6 + 16 * $sizes.Count
    for ($i = 0; $i -lt $sizes.Count; $i++) {
      $dimension = [byte]($sizes[$i] % 256)
      $writer.Write($dimension); $writer.Write($dimension)
      $writer.Write([uint16]0); $writer.Write([uint16]1); $writer.Write([uint16]32)
      $writer.Write([uint32]$frames[$i].Length); $writer.Write([uint32]$offset)
      $offset += $frames[$i].Length
    }
    foreach ($bytes in $frames) { $writer.Write([byte[]]$bytes) }
  } finally { $writer.Dispose() }
} finally {
  $bitmap.Dispose()
}
