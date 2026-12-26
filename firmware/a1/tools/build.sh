#!/usr/bin/env bash
# usage: . <folder of get.sh>/env.sh; build.sh <out folder> board|radio
#   board: left/zephyr/zephyr.hex and right/...: for the A1. Building flashes nothing.
#   radio: sensor and phone for tests/radio, then all simulated rides and their check
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd); mkdir -p "$1"; out=$(realpath "$1")
make() { cmake -GNinja "-DZEPHYR_MODULES=$MODS" "${@:2}" -B "$out/$1" > "$out/$1.log" 2>&1 && ninja -j2 -C "$out/$1" >> "$out/$1.log" 2>&1 || { tail -40 "$out/$1.log"; exit 1; }; }
if [ "$2" = board ]; then
  # file names stand in the image, so without this it would depend on the folders
  map="-fmacro-prefix-map=$(dirname "$ZEPHYR_BASE")=tools -fmacro-prefix-map=$here=a1"
  set -- "$1" "$2" "-DEXTRA_CFLAGS=$map" "-DEXTRA_CXXFLAGS=$map"
  make left -S "$here" -DBOARD=alto_a1 -DEXTRA_CONF_FILE=a1.conf "${@:3}" & a=$!
  make right -S "$here" -DBOARD=alto_a1 -DEXTRA_CONF_FILE=a1.conf -DCONFIG_ALTO_RIGHT=y "${@:3}" & b=$!
  wait $a; wait $b
  for s in left right; do echo $s; grep -E "FLASH:|RAM:" "$out/$s.log"; (cd "$out/$s/zephyr" && sha256sum zephyr.hex); done
else
  export PATH=$GCC_MULTI:$PATH ZEPHYR_TOOLCHAIN_VARIANT=host
  make sensor -S "$here" -DBOARD=nrf52_bsim -DEXTRA_CONF_FILE=tests/radio/sim.conf & a=$!
  make phone -S "$here/tests/radio/phone" -DBOARD=nrf52_bsim & b=$!
  wait $a; wait $b
  "$here/tests/radio/scenarios.sh" "$out/sensor/zephyr/zephyr.exe" "$out/phone/zephyr/zephyr.exe" "$out/rides"
fi
