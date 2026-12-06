#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0
# Build only the kernel Image that boot.img ships.
#
# Mirrors build_kernel.py's environment and config merge exactly, but stops
# after `make Image`: no in-tree modules, no out-of-tree vendor modules and no
# prebuilt staging. Vendor ramdisk/modules come from the stock ROM and are
# never rebuilt here, so this is the same Image the full builder produces.
set -euo pipefail

root=$(pwd)
K=$root/development/kernel
OUT=$root/out/kernel
: "${LLVM_DIR:?LLVM_DIR must point at the clang-18 bin directory}"

test -d "$K" || { echo "::error::$K missing - run repo sync first" >&2; exit 1; }
mkdir -p "$OUT" "$root/out/tmp" "$root/prebuilt/FOGOS/6.1"

export ARCH=arm64
export LLVM="$LLVM_DIR/"
export LLVM_IAS=1
export KBUILD_BUILD_USER=sedona
export KBUILD_BUILD_HOST=build
export PATH="$LLVM_DIR:$PATH"
export TMPDIR="$root/out/tmp"

bash "$K/scripts/kconfig/merge_config.sh" -m -O "$OUT" \
  "$K/arch/arm64/configs/gki_defconfig" \
  "$K/arch/arm64/configs/vendor/blair_GKI.config" \
  "$K/arch/arm64/configs/vendor/ext_config/moto-blair.config" \
  "$K/arch/arm64/configs/vendor/ext_config/moto-blair-fogos.config"

make -C "$K" O="$OUT" -j"$(nproc)" LOCALVERSION= PAHOLE=pahole olddefconfig
make -C "$K" O="$OUT" -j"$(nproc)" LOCALVERSION= PAHOLE=pahole Image

cp "$OUT/arch/arm64/boot/Image" "$root/prebuilt/FOGOS/6.1/Image"
echo "image: $root/prebuilt/FOGOS/6.1/Image ($(stat -c%s "$root/prebuilt/FOGOS/6.1/Image") bytes)"
