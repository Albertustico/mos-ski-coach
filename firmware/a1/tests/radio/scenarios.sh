#!/bin/sh
# usage: scenarios.sh <sensor.exe> <phone.exe> <out folder>
# All simulated rides, several at once, then check.py. Needs BSIM_OUT_PATH.
set -eu
here=$(dirname "$(realpath "$0")") out=$3
mkdir -p "$out"; out=$(realpath "$out"); rm -f "$out"/*.txt
run() { "$here/run.sh" "$sensor" "$phone" "$out" "$@"; }
sensor=$(realpath "$1") phone=$(realpath "$2")
silence() {                                              # <name> <from ms> <to ms>: nothing gets through, on any path
  printf '0 60\n%s000 60\n%s001 140\n%s000 140\n%s001 60\n' "$2" "$2" "$3" "$3" > "$out/$1.att"
  for x in 0 1 2; do for y in 0 1 2; do [ $x = $y ] || echo "$x $y : \"$out/$1.att\""; done; done > "$out/$1.paths"
  echo "-file=$out/$1.paths"
}
run normal 45 -- --  &
run crystals 100 -- -odr=388 -crystal=-90 -xo_drift=90e-6 -- -odr=446 -crystal=90 -xo_drift=-90e-6 &
run second 25 -- -- -- $(silence second 15000 16000) &
run app 36 -- -odr=390 -crystal=-60 -xo_drift=60e-6 -- -odr=443 -crystal=60 -xo_drift=-60e-6 -- $(silence app 15650 16450) &
run stuck 30 -- -still=5 -stuck=10 -- &
run away 30 -- -- -- $(silence away 14000 19000) &
wait
run still 240 -to=12 -- -still=15 -move=215 -- -still=15 -move=215 &
run asleep 35 -to=8 -sleep=10 -- -move=20 -- -move=20 &
run empty 95 -- -empty=12 -charged=35 -- &
wait
python3 "$here/check.py" "$out"
