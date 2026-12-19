# Draws the Quantum Dock 2 icon: a rounded purple tile with a glassy dock bar holding three
# app tiles (the middle one raised, as when magnified) and a running dot. Writes a multi-size
# .ico (16-256 px, PNG frames) and a 256 px PNG preview.
param([string]$OutIco, [string]$OutPng)
Add-Type -AssemblyName System.Drawing

function RoundRect([float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
  $p = New-Object Drawing.Drawing2D.GraphicsPath; $d = 2 * $r
  $p.AddArc($x, $y, $d, $d, 180, 90); $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
  $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90); $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90); $p.CloseFigure(); $p
}
function Draw-Icon([int]$N) {
  $b = New-Object Drawing.Bitmap $N, $N, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [Drawing.Graphics]::FromImage($b); $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'
  $s = $N / 256.0
  # Background tile: violet to deep indigo.
  $bgPath = RoundRect (8 * $s) (8 * $s) (240 * $s) (240 * $s) (56 * $s)
  $bg = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.PointF 0, 0), (New-Object Drawing.PointF $N, $N), ([Drawing.Color]::FromArgb(255, 146, 110, 255)), ([Drawing.Color]::FromArgb(255, 58, 40, 140))
  $g.FillPath($bg, $bgPath)
  # Dock bar: frosted white.
  $bar = RoundRect (34 * $s) (150 * $s) (188 * $s) (58 * $s) (22 * $s)
  $g.FillPath((New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(70, 255, 255, 255))), $bar)
  if ($N -ge 32) { $g.DrawPath((New-Object Drawing.Pen ([Drawing.Color]::FromArgb(110, 255, 255, 255)), ([Math]::Max(1, 3 * $s))), $bar) }
  # App tiles: small, big (magnified), small.
  $tiles = @(@(52, 136, 50, 'FFB86B', 'FF7A59'), @(103, 98, 64, '6EE7F9', '3B82F6'), @(168, 136, 50, '86EFAC', '22C55E'))
  if ($N -le 24) { $tiles = @(@(48, 132, 56, 'FFB86B', 'FF7A59'), @(100, 92, 72, '6EE7F9', '3B82F6'), @(162, 132, 56, '86EFAC', '22C55E')) }
  foreach ($t in $tiles) {
    $x = $t[0] * $s; $y = $t[1] * $s; $w = $t[2] * $s
    $tp = RoundRect $x $y $w $w ($w * 0.26)
    $c1 = [Drawing.ColorTranslator]::FromHtml('#' + $t[3]); $c2 = [Drawing.ColorTranslator]::FromHtml('#' + $t[4])
    $tb = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.PointF $x, $y), (New-Object Drawing.PointF ($x + $w), ($y + $w)), $c1, $c2
    $g.FillPath($tb, $tp)
  }
  # Running dot under the big tile.
  if ($N -ge 24) { $r = 7 * $s; $g.FillEllipse([Drawing.Brushes]::White, (135 * $s - $r), (196 * $s - $r), 2 * $r, 2 * $r) }
  $g.Dispose(); $b
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 128, 256
$frames = @()
# 256 px as PNG; smaller sizes as classic 32-bit bitmaps (read by every Windows API).
function To-Dib($bmp) {
  $n = $bmp.Width; $ms = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $ms
  $w.Write([uint32]40); $w.Write([int32]$n); $w.Write([int32](2 * $n)); $w.Write([uint16]1); $w.Write([uint16]32)
  $w.Write([uint32]0); $w.Write([uint32]0); $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
  for ($y = $n - 1; $y -ge 0; $y--) { for ($x = 0; $x -lt $n; $x++) { $c = $bmp.GetPixel($x, $y); $w.Write([byte]$c.B); $w.Write([byte]$c.G); $w.Write([byte]$c.R); $w.Write([byte]$c.A) } }
  $maskRow = [int]([Math]::Ceiling($n / 32.0) * 4); $w.Write([byte[]](New-Object byte[] ($maskRow * $n)))
  $w.Flush(); return ,([byte[]]$ms.ToArray())
}
foreach ($n in $sizes) {
  $bmp = Draw-Icon $n
  if ($n -eq 256) { $ms = New-Object IO.MemoryStream; $bmp.Save($ms, [Drawing.Imaging.ImageFormat]::Png); [byte[]]$data = $ms.ToArray(); $bmp.Save($OutPng) } else { [byte[]]$data = To-Dib $bmp }
  $frames += , @($n, $data); $bmp.Dispose()
}
# ICO container.
$out = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $out
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$frames.Count)
$offset = 6 + 16 * $frames.Count
foreach ($f in $frames) { $n = $f[0]; $w.Write([byte]($n % 256)); $w.Write([byte]($n % 256)); $w.Write([byte]0); $w.Write([byte]0); $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$f[1].Length); $w.Write([uint32]$offset); $offset += $f[1].Length }
foreach ($f in $frames) { $w.Write([byte[]]$f[1]) }
$w.Flush(); [IO.File]::WriteAllBytes($OutIco, $out.ToArray())
"icon written: $((Get-Item $OutIco).Length) bytes"
