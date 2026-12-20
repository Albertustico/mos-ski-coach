# Renders all parts in parallel to cad/out and validates them
$ErrorActionPreference = 'Stop'
$scad = Join-Path $PSScriptRoot 'mos_capsule.scad'
$out = Join-Path $PSScriptRoot 'out'
New-Item -ItemType Directory -Force $out | Out-Null
$exe = (Get-Command openscad.com -ErrorAction SilentlyContinue).Source
if (-not $exe) { $exe = 'C:\Program Files\OpenSCAD\openscad.com' }
$jobs = foreach ($p in 'bottom', 'top_left', 'usb_flap', 'assembly', 'top_right') {
  Start-Job -ArgumentList $exe, $scad, "$out\$p.stl", $p -ScriptBlock {
    param($exe, $scad, $stl, $p)
    $def = 'part=' + [array]::IndexOf(@('bottom','top_left','usb_flap','assembly','top_right'),$p)
    $log = & $exe -o $stl -D $def $scad 2>&1 | Out-String
    if ($LASTEXITCODE) { throw "$p`n$log" }
    "$p gerendert"
  }
}
$jobs | Wait-Job | Receive-Job
$jobs | Remove-Job
& python (Join-Path $PSScriptRoot 'validate_cad.py')
if ($LASTEXITCODE) { throw 'CAD-Pruefung fehlgeschlagen' }
foreach ($part in 'top_left','top_right','bottom','usb_flap') {
  Copy-Item "$out/$part.stl" "$PSScriptRoot/$part.stl"
}

$files = foreach ($part in 'bottom','top_left','top_right','usb_flap') {
  Join-Path $PSScriptRoot "$part.stl"
}
Compress-Archive -LiteralPath $files -DestinationPath (Join-Path $PSScriptRoot 'MAL_JLC3DP.zip') -Force
