# Runs the host test, then builds MOS_LEFT.uf2 and MOS_RIGHT.uf2
$ErrorActionPreference = 'Stop'
$env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')
$here = $PSScriptRoot
$build = Join-Path $here 'build'
$out = Join-Path $here 'out'
New-Item -ItemType Directory -Force $build, $out | Out-Null

Write-Host '== Host-Test =='
& g++ -std=c++17 -O2 -Wall -Wextra "-I$here\mos_fw" "$here\tests\test_mahony.cpp" -o "$build\test_mahony.exe" -static
if ($LASTEXITCODE) { throw 'Host-Test kompiliert nicht' }
& "$build\test_mahony.exe"
if ($LASTEXITCODE) { throw 'Host-Test rot' }

$coreRoot = Join-Path $env:LOCALAPPDATA 'Arduino15\packages\adafruit\hardware\nrf52'
$conv = Get-ChildItem $coreRoot -Recurse -Filter uf2conv.py -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
if (-not $conv) {
  $conv = Join-Path $build 'uf2conv.py'
  Invoke-WebRequest -UseBasicParsing https://raw.githubusercontent.com/microsoft/uf2/master/utils/uf2conv.py -OutFile $conv
}

foreach ($s in @(@{ Name = 'MOS_LEFT'; Side = 0 }, @{ Name = 'MOS_RIGHT'; Side = 1 })) {
  Write-Host "== $($s.Name) =="
  $sketch = Join-Path $build "$($s.Name)\mos_fw"   # folder name must match the .ino
  $bin = Join-Path $build "$($s.Name)\bin"
  New-Item -ItemType Directory -Force $sketch, $bin | Out-Null
  Copy-Item "$here\mos_fw\*" $sketch -Force
  Set-Content "$sketch\side_config.h" "#define MOS_SIDE $($s.Side)" -Encoding ascii
  & arduino-cli compile --fqbn adafruit:nrf52:feather52840sense --output-dir $bin $sketch
  if ($LASTEXITCODE) { throw "$($s.Name): Kompilierung fehlgeschlagen" }
  $target = Join-Path $out "$($s.Name).uf2"
  $uf2 = Get-ChildItem $bin -Filter *.uf2 | Select-Object -First 1
  if ($uf2) { Copy-Item $uf2.FullName $target -Force }
  else {
    $hex = (Get-ChildItem $bin -Filter *.hex | Select-Object -First 1).FullName
    & python $conv -c -f 0xADA52840 -o $target $hex
    if ($LASTEXITCODE) { throw 'uf2conv fehlgeschlagen' }
  }
  $bytes = [IO.File]::ReadAllBytes($target)
  $magic = [BitConverter]::ToUInt32($bytes, 0)
  $family = [BitConverter]::ToUInt32($bytes, 28)
  if ($magic -ne 0x0A324655 -or $bytes.Length -lt 50kB) { throw "$target ist keine gueltige UF2-Datei" }
  if (-not [Text.Encoding]::ASCII.GetString($bytes).Contains($s.Name)) { throw "$target enthaelt nicht den Namen $($s.Name)" }
  Write-Host ('{0}: {1:N0} Bytes, Magic 0x{2:X8}, Familie 0x{3:X8}' -f $s.Name, $bytes.Length, $magic, $family)
}
Write-Host 'FIRMWARE OK'
