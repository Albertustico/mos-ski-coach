# Runs the pure Swift tests on Windows. Optional: the cloud build runs the same tests on macOS.
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:LOCALAPPDATA 'Programs\Swift'
$bin = Get-ChildItem "$root\Toolchains\*\usr\bin" -ErrorAction SilentlyContinue | Select-Object -Last 1
$rt = Get-ChildItem "$root\Runtimes\*\usr\bin" -ErrorAction SilentlyContinue | Select-Object -Last 1
$sdk = Get-ChildItem "$root\Platforms\*\Windows.platform\Developer\SDKs\Windows.sdk" -ErrorAction SilentlyContinue | Select-Object -Last 1
if (-not $bin -or -not $sdk) { Write-Host 'Swift ist nicht installiert, Test uebersprungen.'; exit 0 }
$env:Path = "$($bin.FullName);$($rt.FullName);$env:Path"
$env:SDKROOT = $sdk.FullName
$pkg = Join-Path $PSScriptRoot '..\ios\Packages\MosKit'
$build = Join-Path $env:LOCALAPPDATA 'Temp\moskit-build'   # short path without spaces
$ErrorActionPreference = 'Continue'
& swift test --package-path $pkg --scratch-path $build 2>&1 | ForEach-Object { "$_" }
exit $LASTEXITCODE
