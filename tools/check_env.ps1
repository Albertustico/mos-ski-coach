# Prueft alle Werkzeuge und gibt eine Tabelle OK/FEHLT aus. Exitcode 1, wenn ein Pflichtwerkzeug fehlt.
# Historisch: der Arduino-Teil gilt fuer das fruehere Feather-Board. M5StickC PLUS2: siehe tools/bench/BENCH.md
$env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')
$ErrorActionPreference = 'Continue'

function Get-ToolLine([string]$exe, [string[]]$arguments, [string]$fallback) {
  $cmd = (Get-Command $exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
  if (-not $cmd -and $fallback -and (Test-Path $fallback)) { $cmd = $fallback }
  if (-not $cmd) { return $null }
  $out = & $cmd @arguments 2>&1 | ForEach-Object { "$_" } | Where-Object { $_.Trim() } | Select-Object -First 1
  return "$out".Trim()
}

$tools = @(
  @('winget',      'winget',       @('--version'), $null),
  @('Git',         'git',          @('--version'), $null),
  @('Python 3.12', 'python',       @('--version'), $null),
  @('OpenSCAD',    'openscad.com', @('--version'), 'C:\Program Files\OpenSCAD\openscad.com'),
  @('Arduino CLI', 'arduino-cli',  @('version'),   $null),
  @('FFmpeg',      'ffmpeg',       @('-version'),  $null),
  @('GitHub CLI',  'gh',           @('--version'), $null),
  @('GCC',         'g++',          @('--version'), $null)
)
$rows = foreach ($t in $tools) {
  $v = Get-ToolLine $t[1] $t[2] $t[3]
  $state = if ($v) { 'OK' } else { 'FEHLT' }
  if ($v -and $v.Length -gt 70) { $v = $v.Substring(0, 70) }
  [pscustomobject]@{ Werkzeug = $t[0]; Status = $state; Version = $v }
}

$core = if (Get-Command arduino-cli -ErrorAction SilentlyContinue) { & arduino-cli core list 2>$null | Select-String 'adafruit:nrf52' }
$state = if ($core) { 'OK' } else { 'FEHLT' }
$rows += [pscustomobject]@{ Werkzeug = 'Arduino-Core adafruit:nrf52'; Status = $state; Version = (("$core" -split '\s+') | Select-Object -Index 1) }

$modules = 'numpy', 'trimesh', 'edge_tts', 'requests', 'PIL', 'pmtiles', 'shapely', 'skimage', 'pyproj', 'mapbox_vector_tile', 'mutagen', 'pytest', 'scipy', 'rtree', 'networkx'
$code = 'import importlib.util,sys;print(chr(44).join(m for m in sys.argv[1:] if importlib.util.find_spec(m) is None))'
$missing = & python -c $code @modules
$state = if ($LASTEXITCODE -eq 0 -and -not "$missing".Trim()) { 'OK' } else { 'FEHLT' }
$rows += [pscustomobject]@{ Werkzeug = 'Python-Pakete'; Status = $state; Version = $(if ("$missing".Trim()) { "fehlt: $missing" } else { "$($modules.Count) vorhanden" }) }

$swift = Test-Path (Join-Path $env:LOCALAPPDATA 'Programs\Swift\Toolchains\*\usr\bin\swift.exe')
$rows += [pscustomobject]@{ Werkzeug = 'Swift (optional)'; Status = $(if ($swift) { 'OK' } else { 'optional' }); Version = '' }

$rows | Format-Table -AutoSize | Out-String -Width 140 | Write-Host
if ($rows | Where-Object { $_.Status -eq 'FEHLT' }) { Write-Host 'UMGEBUNG UNVOLLSTAENDIG'; exit 1 }
Write-Host 'UMGEBUNG OK'
exit 0
