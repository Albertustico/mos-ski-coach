param([switch]$PackOnly)
$ErrorActionPreference = 'Stop'
$scad = Join-Path $PSScriptRoot 'mos_capsule.scad'
$out = Join-Path $PSScriptRoot 'out/pro'
New-Item -ItemType Directory -Force $out | Out-Null
$exe = (Get-Command openscad.com -ErrorAction SilentlyContinue).Source
if (-not $exe) { $exe = 'C:\Program Files\OpenSCAD\openscad.com' }
$parts = @('body_shell','front_plate_left','front_plate_right','hinged_clip','usb_flap','light_pipe','metal_latch')
if (!$PackOnly) {
$jobs = foreach ($p in $parts) {
  $index = [array]::IndexOf($parts,$p)
  Start-Job -ArgumentList $exe,$scad,"$out/$p.stl",$index -ScriptBlock {
    param($exe,$scad,$file,$index)
    $log = & $exe -o $file -D "part=$index" $scad 2>&1 | Out-String
    if ($LASTEXITCODE) { throw "$file $log" }
    "$file $log"
  }
}
$jobs | Wait-Job | Receive-Job
$jobs | Remove-Job
}
& python (Join-Path $PSScriptRoot 'validate_cad.py')
if ($LASTEXITCODE) { throw 'CAD-Pruefung fehlgeschlagen' }
$files = foreach ($part in $parts) {
  Copy-Item "$out/$part.stl" "$PSScriptRoot/$part.stl"
  Join-Path $PSScriptRoot "$part.stl"
}
Copy-Item "$out/body_shell.stl" "$PSScriptRoot/bottom.stl"
$files += Join-Path $PSScriptRoot 'MATERIALS.csv'
$files += Join-Path $PSScriptRoot 'JLC3DP_ORDER_GUIDE.md'
Compress-Archive -LiteralPath $files -DestinationPath (Join-Path $PSScriptRoot 'MAL_JLC3DP_PRO.zip') -Force
Copy-Item "$PSScriptRoot/MAL_JLC3DP_PRO.zip" "$PSScriptRoot/MAL_JLC3DP_LUXURY.zip"
