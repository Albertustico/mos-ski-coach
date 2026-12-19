# Fuehrt alle lokalen Pruefungen und Builds aus.
#   .\tools\build_all.ps1            nacheinander
#   .\tools\build_all.ps1 -Parallel  gleichzeitig (schneller, braucht mehr Rechenleistung)
param([switch]$Parallel)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$logs = Join-Path $env:TEMP 'mos-build-logs'
New-Item -ItemType Directory -Force $logs | Out-Null

$steps = @(
  @('Werkzeuge',          "& '$root\tools\check_env.ps1'"),
  @('Python-Tests',       "python -m pytest -q '$root\tools\ref'"),
  @('Firmware',           "& '$root\firmware\build.ps1'"),
  @('Gehaeuse',           "& '$root\cad\export.ps1'"),
  @('Karten SkiWelt',     "python '$root\maps\build_maps.py' --profile skiwelt"),
  @('Audio',              "python '$root\audio\gen_audio.py'"),
  @('Swift-Tests',        "& '$root\tools\swift_test.ps1'"),
  @('Einkaufsliste',      "python '$root\tools\make_shopping_list.py' --offline")
)
$run = {
  param($name, $code, $log, $root)
  $env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')
  $env:PYTHONIOENCODING = 'utf-8'
  Set-Location $root
  $t = Get-Date
  $full = "`$ErrorActionPreference='Continue'; $code; exit `$LASTEXITCODE"
  & powershell.exe -NoProfile -ExecutionPolicy Bypass -Command $full *> $log
  [pscustomobject]@{ Schritt = $name; Ergebnis = $(if ($LASTEXITCODE) { 'FEHLER' } else { 'OK' }); Sekunden = [int]((Get-Date) - $t).TotalSeconds; Log = $log }
}

$results = @()
$jobs = @()
foreach ($s in $steps) {
  $log = Join-Path $logs (($s[0] -replace '[^A-Za-z0-9]', '_') + '.log')
  if ($Parallel) { $jobs += Start-Job -ScriptBlock $run -ArgumentList $s[0], $s[1], $log, $root }
  else {
    Write-Host "== $($s[0]) =="
    $results += & $run $s[0] $s[1] $log $root
  }
}
if ($Parallel) {
  $results = $jobs | Wait-Job | Receive-Job
  $jobs | Remove-Job
}
$results | Select-Object Schritt, Ergebnis, Sekunden, Log | Format-Table -AutoSize | Out-String -Width 160 | Write-Host
$bad = @($results | Where-Object { $_.Ergebnis -ne 'OK' })
foreach ($b in $bad) {
  Write-Host "---- $($b.Schritt): letzte Zeilen ----"
  Get-Content $b.Log -Tail 25 | Write-Host
}
if ($bad.Count) { Write-Host 'BUILD FEHLGESCHLAGEN'; exit 1 }
Write-Host 'ALLES OK'
exit 0
