#!/bin/sh
# usage: run.sh <empty work folder> [folder with ST's lsm6ds3tr-c_reg.c/.h]
set -eu
cd "$(dirname "$0")/.."
w=${1:?work folder}; mkdir -p "$w"
(cd from_2.3 && sha256sum -c --quiet SHA256SUMS)
g++ -std=c++17 -O2 -Wall -Wextra -Wno-unused-variable tests/test_core.cpp -o "$w/test_core"; "$w/test_core"
g++ -std=c++14 -O2 -fsanitize=address,undefined -fno-sanitize-recover -Wno-unused-variable tests/test_core.cpp -o "$w/checked"; "$w/checked" > /dev/null
if [ -n "${2:-}" ]; then
  gcc -O1 -c "-I$2" "$2/lsm6ds3tr-c_reg.c" -o "$w/st.o"
  g++ -std=c++17 -Wno-unused-variable "-I$2" tests/against_st.cpp "$w/st.o" -o "$w/against_st"; "$w/against_st"
fi
