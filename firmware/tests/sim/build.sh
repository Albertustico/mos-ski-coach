#!/bin/sh
# build.sh <folder of the sketch> <program>
here=$(cd "$(dirname "$0")" && pwd)
exec g++ -std=c++17 -O2 -Wall -Wextra -Wno-unused-parameter -Wno-missing-field-initializers -I"$here" -I"$1" -DSKETCH="\"$1/mos_fw.ino\"" "$here/sim.cpp" -o "$2"
