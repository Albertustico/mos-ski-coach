#!/bin/sh
# All tests without hardware. Firmware 2.2 is taken from the commit in reference_2.2/README.md. usage: run.sh <empty work folder>
set -eu
cd "$(dirname "$0")/.."
w=${1:?work folder}; mkdir -p "$w/old"
(cd .. && git archive 96a6574 firmware/mos_fw) | tar x -C "$w/old"
(cd .. && sha256sum -c firmware/reference_2.2/SHA256SUMS)
for t in mahony atom v23; do
  g++ -std=c++17 -O2 -Wall -Wextra -Wno-unused-variable -Imos_fw "tests/test_$t.cpp" -o "$w/$t"; "$w/$t"; echo "$t ok"
done
tests/sim/build.sh "$w/old/firmware/mos_fw" "$w/sim22" & tests/sim/build.sh "$PWD/mos_fw" "$w/sim23"; wait
python3 tests/sim/check.py "$w/sim22" "$w/sim23"
