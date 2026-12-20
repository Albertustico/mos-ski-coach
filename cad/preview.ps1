# Requires PowerShell 7.4+ (native binary pipes), g++ and ffmpeg.
#Requires -Version 7.4
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    $exe = Join-Path ([System.IO.Path]::GetTempPath()) "mal-$PID.exe"
    & g++ -O3 -std=c++17 -static preview.cpp -o $exe
    if ($LASTEXITCODE) { throw 'Renderer compilation failed' }
    & $exe 2400 4 | ffmpeg -loglevel error -y -f image2pipe -vcodec ppm -i pipe:0 -frames:v 1 preview_mal_exploded.png
    if ($LASTEXITCODE) { throw 'PNG encoding failed' }
} finally {
    Pop-Location
}
