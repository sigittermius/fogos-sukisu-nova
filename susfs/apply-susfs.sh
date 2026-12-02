#!/usr/bin/env bash
# Integrasi SUSFS (subset aman) ke kernel tree + source SukiSU-Nova.
#
# Wajib dijalankan SETELAH Nova di-clone ke drivers/kernelsu dan SEBELUM
# kernel di-compile. Dipakai oleh workflow (F4/F5), tapi bisa dijalankan
# manual untuk uji lokal.
#
#   KERNEL_DIR=.../development/kernel KSU_DIR=.../development/kernel/drivers/kernelsu \
#     bash susfs/apply-susfs.sh
#
# Exit non-zero = berhenti, jangan lanjut build.

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
KERNEL_DIR="${KERNEL_DIR:-$(pwd)}"
KSU_DIR="${KSU_DIR:-$KERNEL_DIR/drivers/kernelsu}"
PATCH="$HERE/susfs-6.1-fogos.patch"
COMPAT="$HERE/susfs_nova_compat.c"
KCONFIG="$HERE/Kconfig.susfs"

die() { echo "ERROR: $*" >&2; exit 1; }

[ -f "$PATCH" ]  || die "patch tidak ada: $PATCH"
[ -f "$COMPAT" ] || die "compat tidak ada: $COMPAT"
# Layout Nova bisa dua rupa: isi kernel/ langsung di KSU_DIR (seperti
# integrasi repo ini: cp -a nova-src/kernel drivers/kernelsu), atau di
# KSU_DIR/kernel. Deteksi supaya skrip tidak bergantung pada salah satu.
if [ -d "$KSU_DIR/kernel" ] && [ -f "$KSU_DIR/kernel/Kbuild" ]; then
  KSU_ROOT="$KSU_DIR/kernel"
else
  KSU_ROOT="$KSU_DIR"
fi
[ -f "$KSU_ROOT/Kbuild" ] || die "Kbuild Nova tidak ada di $KSU_ROOT (KSU_DIR=$KSU_DIR)"

echo "== 1/5 patch kernel (harus bersih, tanpa fuzz) =="
cd "$KERNEL_DIR"
if grep -q 'CONFIG_KSU_SUSFS' fs/Makefile; then
  echo "   sudah ter-patch, dilewati"
else
  patch -p1 -F0 --forward < "$PATCH"
fi
grep -q 'obj-$(CONFIG_KSU_SUSFS) += susfs.o' fs/Makefile \
  || die "fs/Makefile tidak memuat susfs.o"

echo "== 2/5 pasang compat layer =="
cp "$COMPAT" "$KSU_ROOT/extension/susfs_nova_compat.c"
if ! grep -q 'susfs_nova_compat.o' "$KSU_ROOT/Kbuild"; then
  printf '\n# SUSFS <-> Nova compatibility layer\nkernelsu-objs += extension/susfs_nova_compat.o\n' \
    >> "$KSU_ROOT/Kbuild"
fi

echo "== 3/5 sisipkan Kconfig SUSFS =="
if ! grep -q '^config KSU_SUSFS$' "$KSU_ROOT/Kconfig"; then
  printf '\n' >> "$KSU_ROOT/Kconfig"
  cat "$KCONFIG" >> "$KSU_ROOT/Kconfig"
fi

echo "== 4/5 buka akses ksu_selinux_hide_{enabled,running} =="
# Patch kernel mendeklarasikan keduanya sebagai extern (dipakai
# security/selinux/hooks.c, selinuxfs.c); Nova menyimpannya static.
SH="$KSU_ROOT/feature/selinux_hide.c"
[ -f "$SH" ] || die "tidak ada $SH"
sed -i 's/^static bool ksu_selinux_hide_enabled/__maybe_unused bool ksu_selinux_hide_enabled/; s/^static bool ksu_selinux_hide_running/__maybe_unused bool ksu_selinux_hide_running/; s/^static struct page \*fake_status/struct page *fake_status/' "$SH"
grep -q '^__maybe_unused bool ksu_selinux_hide_running' "$SH" \
  || die "gagal membuka ksu_selinux_hide_running (format file berubah?)"
# Patch kernel memakai extern struct page *fake_status (security/selinux/
# selinuxfs.c). Di Nova variabel itu static, jadi harus dibuka juga; tanpa
# ini linker berhenti dengan "undefined symbol: fake_status".
grep -q '^struct page \*fake_status' "$SH" \
  || die "gagal membuka fake_status (format file berubah?)"

echo "== 5/5 gate simbol (gagal cepat sebelum compile 45 menit) =="
missing=0
for s in fs/susfs.c include/linux/susfs.h include/linux/susfs_def.h \
         "$KSU_ROOT/extension/susfs_nova_compat.c"; do
  [ -f "$KERNEL_DIR/$s" ] || [ -f "$s" ] || { echo "   HILANG: $s"; missing=1; }
done
for s in susfs_is_current_ksu_domain susfs_ksu_sid ksu_handle_sys_reboot \
         susfs_nova_su_compat_key susfs_nova_handle_setresuid \
         fake_status_initialize_key; do
  grep -q "\b$s\b" "$KSU_ROOT/extension/susfs_nova_compat.c" \
    || { echo "   compat tidak mendefinisikan $s"; missing=1; }
done
[ "$missing" -eq 0 ] || die "gate simbol gagal"

echo "OK: SUSFS siap dikompile (subset aman)"
