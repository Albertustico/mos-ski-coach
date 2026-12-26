#!/usr/bin/env bash
# usage: get.sh <folder>: everything that building and the radio simulation need, about 2.5 GB, all versions fixed except
# the three tools from nix (used: dtc 1.8.1, gperf 3.3, gcc 16.2.0). Needs git, curl,
# python3, cmake, ninja and nix (for dtc, gperf and a gcc that also builds 32-bit programs, which BabbleSim needs). Writes <folder>/env.sh.
set -euo pipefail
mkdir -p "${1:?folder}"; w=$(realpath "$1"); cd "$w"
zephyr=4e66dbffab0d56bca34990519c5d1cdcc98dcf36                          # v4.5.1; west.yml in it fixes the revisions of all modules
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=advice.detachedHead GIT_CONFIG_VALUE_0=false
clone() {                                                                # <address> <revision> <folder>
  [ -e "$3/.git/done" ] && return
  mkdir -p "$3"; git -C "$3" init -q; git -C "$3" fetch -q --depth 1 "$1" "$2"; git -C "$3" checkout -q FETCH_HEAD; touch "$3/.git/done"
}
clone https://github.com/zephyrproject-rtos/zephyr $zephyr zephyr
revision() { python3 -c '
import re, sys
print(re.search(r"- name: " + re.escape(sys.argv[1]) + r"\n(?:      .*\n)*?      revision: (\w+)", open("zephyr/west.yml").read())[1])' "$1"; }
jobs=()
module() { clone "https://github.com/$1" "$(revision "$2")" "$3" & jobs+=($!); }
module zephyrproject-rtos/cmsis_6 cmsis_6 modules/cmsis_6
module zephyrproject-rtos/hal_nordic hal_nordic modules/hal_nordic
module zephyrproject-rtos/mbedtls mbedtls modules/mbedtls
module zephyrproject-rtos/tf-psa-crypto tf-psa-crypto modules/tf-psa-crypto
module BabbleSim/ext_nRF_hw_models nrf_hw_models modules/nrf_hw_models
module BabbleSim/base babblesim_base bsim/components
for n in ext_2G4_channel_NtNcable ext_2G4_channel_multiatt ext_2G4_libPhyComv1 ext_2G4_modem_BLE_simple ext_2G4_modem_magic ext_2G4_phy_v1 ext_libCryptov1; do
  module BabbleSim/$n babblesim_$n bsim/parts/$n
done
for j in "${jobs[@]}"; do wait "$j"; done
cp -r bsim/parts/* bsim/components/
ln -sf components/common/Makefile bsim/Makefile

sdk=https://github.com/zephyrproject-rtos/sdk-ng/releases/download/v1.0.1
while read -r sum file; do
  [ -e "$file" ] || curl -sSfLo "$file" "$sdk/$file"
  echo "$sum  $file" | sha256sum -c --quiet
done <<'S'
ca9bc0ff66fafca1dac9d592a36d953cf16d096a9d09b1c0357f021cf9f6a7eb  zephyr-sdk-1.0.1_linux-x86_64_minimal.tar.xz
21b85981cb5a1818d9bc53d82af80f208946ec038b982ff1907287572ed3a634  toolchain_gnu_linux-x86_64_arm-zephyr-eabi.tar.xz
S
[ -d zephyr-sdk-1.0.1/gnu/arm-zephyr-eabi ] || {
  tar xf zephyr-sdk-1.0.1_linux-x86_64_minimal.tar.xz
  mkdir -p zephyr-sdk-1.0.1/gnu; tar xf toolchain_gnu_linux-x86_64_arm-zephyr-eabi.tar.xz -C zephyr-sdk-1.0.1/gnu
}
[ -d venv ] || { python3 -m venv venv; venv/bin/pip -q install -r zephyr/scripts/requirements-base.txt; }
bin() {
  local p; p=$(nix build --no-link --print-out-paths "nixpkgs#$1")
  for p in $p; do [ -d "$p/bin" ] && { echo "$p/bin"; return; }; done; return 1
}
gcc=$(bin gcc_multi); dtc=$(bin dtc); gperf=$(bin gperf)
cat > env.sh <<S
export ZEPHYR_BASE=$w/zephyr ZEPHYR_SDK_INSTALL_DIR=$w/zephyr-sdk-1.0.1
export PATH=$w/venv/bin:$dtc:$gperf:\$PATH GCC_MULTI=$gcc
export BSIM_OUT_PATH=$w/bsim BSIM_COMPONENTS_PATH=$w/bsim/components
export MODS="$w/modules/cmsis_6;$w/modules/hal_nordic;$w/modules/mbedtls;$w/modules/tf-psa-crypto;$w/modules/nrf_hw_models"
S
(. ./env.sh; PATH=$gcc:$PATH make -s -C bsim everything -j"$(nproc)" > bsim.log 2>&1) || { tail -20 bsim.log; exit 1; }
echo "ready: . $w/env.sh"
