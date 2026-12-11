# Generates the app icons (opaque 1024x1024 PNGs) with System.Drawing.
# The mark: a packet drawn as a bar of byte cells, cut after the second cell, the two pieces apart.
#   AppIcon.png       white bar on pine (light)
#   AppIcon-Dark.png  pine bar on near-black (dark)
param([string]$Out = "App/Assets.xcassets/AppIcon.appiconset")
Add-Type -AssemblyName System.Drawing

function RoundRect($g, $brush, [single]$x, [single]$y, [single]$w, [single]$h, [single]$r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = 2 * $r
    $p.AddArc($x, $y, $d, $d, 180, 90)
    $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
    $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $p.CloseFigure()
    $g.FillPath($brush, $p)
    $p.Dispose()
}

function Draw-Icon([string]$path, $bg, $strong, $soft) {
    $bmp = New-Object System.Drawing.Bitmap 1024, 1024
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear($bg)
    $cell = 100; $gap = 16; $cut = 72; $h = 172; $y = (1024 - $h) / 2
    $total = 6 * $cell + 4 * $gap + $cut
    $x = (1024 - $total) / 2
    $sb = New-Object System.Drawing.SolidBrush $strong
    $wb = New-Object System.Drawing.SolidBrush $soft
    for ($i = 0; $i -lt 6; $i++) {
        $brush = if ($i -lt 2) { $sb } else { $wb }
        $dy = if ($i -lt 2) { -50 } else { 0 }
        RoundRect $g $brush $x ($y + $dy) $cell $h 22
        $x += $cell + $(if ($i -eq 1) { $cut } else { $gap })
    }
    $sb.Dispose(); $wb.Dispose(); $g.Dispose()
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
}

$pine = [System.Drawing.Color]::FromArgb(255, 0x12, 0x80, 0x5C)
$night = [System.Drawing.Color]::FromArgb(255, 0x11, 0x17, 0x1D)
$white = [System.Drawing.Color]::FromArgb(255, 255, 255, 255)
$whiteSoft = [System.Drawing.Color]::FromArgb(255, 0x9F, 0xD3, 0xC1)
$mint = [System.Drawing.Color]::FromArgb(255, 0x3C, 0xC4, 0x8F)
$mintSoft = [System.Drawing.Color]::FromArgb(255, 0x1F, 0x4A, 0x3B)
Draw-Icon (Join-Path $Out "AppIcon.png") $pine $white $whiteSoft
Draw-Icon (Join-Path $Out "AppIcon-Dark.png") $night $mint $mintSoft
