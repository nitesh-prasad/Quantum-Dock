# Makes @Resources\Images\System\quantum-dock.ico, the Quantum Dock 2 icon: the README's Milky Way emoji (U+1F30C) as Windows draws it in colour.
# WPF and GDI+ can only draw emoji in one colour, so Microsoft Edge renders it (headless, no
# window) to a transparent 512 px PNG; this script then crops it to the picture and writes a
# multi-size .ico (256 px as PNG, smaller sizes as 32-bit bitmaps every Windows API reads).
param([string]$OutIco = (Join-Path $PSScriptRoot '..\@Resources\Images\System\quantum-dock.ico'), [string]$OutPng = (Join-Path $env:TEMP 'qd-icon\quantum-dock-256.png'), [int]$CodePoint = 0x1F30C)
$work = Join-Path $env:TEMP 'qd-icon'; New-Item -ItemType Directory -Force $work | Out-Null
$edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
$html = Join-Path $work 'emoji.html'; $src512 = Join-Path $work 'emoji-512.png'
Set-Content $html -Encoding UTF8 -Value ('<!DOCTYPE html><html><head><meta charset="utf-8"><style>html,body{margin:0;background:transparent}div{width:512px;height:512px;display:flex;align-items:center;justify-content:center;font:400px/1 "Segoe UI Emoji"}</style></head><body><div>&#xCODE;</div></body></html>').Replace('CODE', $CodePoint.ToString('X'))
Remove-Item $src512 -ErrorAction SilentlyContinue
$p = Start-Process $edge -ArgumentList '--headless=new', '--disable-gpu', '--hide-scrollbars', "--user-data-dir=`"$work\profile`"", '--default-background-color=00000000', '--window-size=512,512', "--screenshot=`"$src512`"", "`"file:///$($html -replace '\\','/')`"" -PassThru -WindowStyle Hidden
$p.WaitForExit(30000) | Out-Null
if (-not (Test-Path $src512)) { throw 'Edge did not render the emoji' }
Add-Type -AssemblyName System.Drawing

# Crops the drawn glyph to its visible pixels and centres it in a square of size n.
function Fit-Emoji([int]$n) {
  $big = New-Object System.Drawing.Bitmap $src512
  $minX = 512; $minY = 512; $maxX = -1; $maxY = -1
  for ($y = 0; $y -lt 512; $y += 2) { for ($x = 0; $x -lt 512; $x += 2) { if ($big.GetPixel($x, $y).A -gt 10) { if ($x -lt $minX) { $minX = $x }; if ($x -gt $maxX) { $maxX = $x }; if ($y -lt $minY) { $minY = $y }; if ($y -gt $maxY) { $maxY = $y } } } }
  $side = [Math]::Max($maxX - $minX, $maxY - $minY) + 4
  $cx = ($minX + $maxX) / 2; $cy = ($minY + $maxY) / 2
  $out = New-Object System.Drawing.Bitmap $n, $n, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [System.Drawing.Graphics]::FromImage($out); $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
  $g.DrawImage($big, (New-Object System.Drawing.RectangleF 0, 0, $n, $n), (New-Object System.Drawing.RectangleF ($cx - $side / 2), ($cy - $side / 2), $side, $side), [System.Drawing.GraphicsUnit]::Pixel)
  $g.Dispose(); $big.Dispose(); $out
}
function To-Dib($bmp) {
  $n = $bmp.Width; $ms = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $ms
  $w.Write([uint32]40); $w.Write([int32]$n); $w.Write([int32](2 * $n)); $w.Write([uint16]1); $w.Write([uint16]32)
  $w.Write([uint32]0); $w.Write([uint32]0); $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
  for ($y = $n - 1; $y -ge 0; $y--) { for ($x = 0; $x -lt $n; $x++) { $c = $bmp.GetPixel($x, $y); $w.Write([byte]$c.B); $w.Write([byte]$c.G); $w.Write([byte]$c.R); $w.Write([byte]$c.A) } }
  $w.Write([byte[]](New-Object byte[] ([int]([Math]::Ceiling($n / 32.0) * 4) * $n)))
  $w.Flush(); return , ([byte[]]$ms.ToArray())
}
$frames = @()
foreach ($n in 16, 20, 24, 32, 40, 48, 64, 128, 256) {
  $bmp = Fit-Emoji $n
  if ($n -eq 256) { $ms = New-Object IO.MemoryStream; $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); [byte[]]$data = $ms.ToArray(); $bmp.Save($OutPng) } else { [byte[]]$data = To-Dib $bmp }
  $frames += , @($n, $data); $bmp.Dispose()
}
$out = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $out
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$frames.Count)
$offset = 6 + 16 * $frames.Count
foreach ($f in $frames) { $n = $f[0]; $w.Write([byte]($n % 256)); $w.Write([byte]($n % 256)); $w.Write([byte]0); $w.Write([byte]0); $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$f[1].Length); $w.Write([uint32]$offset); $offset += $f[1].Length }
foreach ($f in $frames) { $w.Write([byte[]]$f[1]) }
$w.Flush(); [IO.File]::WriteAllBytes($OutIco, $out.ToArray())
"icon written: $((Get-Item $OutIco).Length) bytes"
