#!/bin/sh
# usage: run.sh <sensor.exe> <phone.exe> <out folder> <name> <seconds> [phone options] -- [left] -- [right] [-- channel options]
# One simulation with two sensors and one phone. Needs BSIM_OUT_PATH. Writes <out>/<name>.phone.txt, .left.txt, .right.txt
set -eu
sensor=$1 phone=$2 out=$3 name=$4 seconds=$5; shift 5
p= l= r= c= n=0
for a in "$@"; do
  if [ "$a" = -- ]; then n=$((n + 1)); continue; fi
  case $n in 0) p="$p $a";; 1) l="$l $a";; 2) r="$r $a";; 3) c="$c $a";; esac
done
mkdir -p "$out"; out=$(realpath "$out")
cd "$BSIM_OUT_PATH/bin"
"$phone" -s="$name" -d=0 $p > "$out/$name.phone.txt" 2>&1 &
"$sensor" -s="$name" -d=1 $l > "$out/$name.left.txt" 2>&1 &
"$sensor" -s="$name" -d=2 -right $r > "$out/$name.right.txt" 2>&1 &
./bs_2G4_phy_v1 -s="$name" -D=3 -sim_length="${seconds}e6" -defmodem=BLE_simple -channel=multiatt -argschannel -at=60 $c > "$out/$name.radio.txt" 2>&1
wait
