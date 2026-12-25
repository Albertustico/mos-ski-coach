$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
New-Item -ItemType Directory -Force "$here/build","$here/out/2.3" | Out-Null
foreach ($test in 'mahony','atom','v23') {
  & g++ -std=c++17 -O2 "-I$here/mos_fw" "$here/tests/test_$test.cpp" -o "$here/build/$test.exe" -static
  if ($LASTEXITCODE) { throw "compile $test" }
  & "$here/build/$test.exe"
  if ($LASTEXITCODE) { throw "test $test" }
}
foreach ($side in 0,1) {
  $name = @('MOS_LEFT','MOS_RIGHT')[$side]
  & arduino-cli compile -b esp32:esp32:m5stack_stickc_plus2 --build-property "compiler.cpp.extra_flags=-DMOS_SIDE=$side" --output-dir "$here/build/$name" "$here/mos_fw"
  if ($LASTEXITCODE) { throw "compile $name" }
  Copy-Item "$here/build/$name/mos_fw.ino.merged.bin" "$here/out/2.3/$name.bin"
}
