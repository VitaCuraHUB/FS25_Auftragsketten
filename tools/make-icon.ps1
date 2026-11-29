# Creates icon_auftragsketten.dds (256x256, uncompressed A8R8G8B8): three chain links on green.
# Usage: powershell -ExecutionPolicy Bypass -File tools\make-icon.ps1
param([string]$Out = (Join-Path $PSScriptRoot '..\icon_auftragsketten.dds'))

$w = 256; $h = 256
$ms = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter($ms)
$bw.Write([byte[]][char[]]'DDS ')
$bw.Write([int]124); $bw.Write([int]0x100F); $bw.Write([int]$h); $bw.Write([int]$w)
$bw.Write([int]($w * 4)); $bw.Write([int]0); $bw.Write([int]0)
for ($i = 0; $i -lt 11; $i++) { $bw.Write([int]0) }
$bw.Write([int]32); $bw.Write([int]0x41); $bw.Write([int]0); $bw.Write([int]32)
$bw.Write([int]0x00FF0000); $bw.Write([int]0x0000FF00); $bw.Write([int]0x000000FF); $bw.Write([int]0xFF000000)
$bw.Write([int]0x1000); $bw.Write([int]0); $bw.Write([int]0); $bw.Write([int]0); $bw.Write([int]0)


# three chain links (rings stretched horizontally), the middle one a bit higher
function Test-InChain([int]$x, [int]$y) {
    foreach ($c in @(@(70, 140), @(128, 116), @(186, 140))) {
        $dx = ($x - $c[0]) / 46.0; $dy = ($y - $c[1]) / 30.0
        $d = $dx * $dx + $dy * $dy
        $dxi = ($x - $c[0]) / 30.0; $dyi = ($y - $c[1]) / 15.0
        $di = $dxi * $dxi + $dyi * $dyi
        if ($d -le 1.0 -and $di -ge 1.0) { return $true }
    }
    return $false
}

for ($y = 0; $y -lt $h; $y++) {
    for ($x = 0; $x -lt $w; $x++) {
        $g = [int](120 + 60 * (1 - $y / $h))
        $r = 30; $b = 40; $a = 255
        if (Test-InChain $x $y) { $r = 245; $g = 205; $b = 90 }
        $bw.Write([byte]$b); $bw.Write([byte]$g); $bw.Write([byte]$r); $bw.Write([byte]$a)
    }
}
$bw.Flush()
[IO.File]::WriteAllBytes((Resolve-Path -LiteralPath (Split-Path $Out)).Path + '\' + (Split-Path $Out -Leaf), $ms.ToArray())
Write-Host "geschrieben: $Out"
