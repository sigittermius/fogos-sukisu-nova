# SukiSU-Nova root-only untuk fogos — catatan build

Workflow baru: `.github/workflows/build-sukisu-nova.yml`
Workflow lama `build-bakasu.yml` **tidak diubah** dan tetap bisa dipakai.

## Varian ini

- Sumber root: **SukiSU-Nova `v3.0.0`**, commit pin
  `c60f21b9e00e35e898f8d21e0612465b76b9beec`
- Config: `CONFIG_KSU=y`, `CONFIG_KSU_MANUAL_SU=y`
- `CONFIG_KPM` **off**, tanpa SUSFS, tanpa `CONFIG_KSU_MANUAL_HOOK`
- Hook memakai kprobes/LSM bawaan Nova (`CONFIG_KPROBES`, `CONFIG_EXT4_FS`)
- Output: `boot-sukisu-nova.img` (artifact `fogos-sukisu-nova`)

## Kenapa tidak sekadar ganti ref di workflow lama

| Workflow lama (BakaSU) | Workflow Nova ini |
|---|---|
| `setup.sh` dari `Baka-SU/BakaSU` | source GitHub `SukiSU-Nova` di-pin by SHA |
| `apply_ksu_hooks.py` + `CONFIG_KSU_MANUAL_HOOK` | **tidak dipakai** (Nova pakai kprobes/LSM) |
| Patch SUSFS + `susfs_fixup.py` + 15 symbol check | **dihapus** (Nova tidak punya `CONFIG_KSU_SUSFS`) |
| cek `config KSU_SUSFS` di Kconfig | cek `config KSU` + `config KSU_MANUAL_SU` + `config KPM` |

Jebakan yang tetap dipertahankan: vermagic `6.1.145-android14-0-sedona`,
`MODULE_SIG_PROTECT` off, demote `-Werror`, patch `build/prebuilt.py`,
collector error, ccache, dan ramdisk stock byte-per-byte lewat `repack_boot.py`.

## Gerbang murah (biar tidak nunggu 45 menit hanya untuk error sepele)

- **Gerbang 0** (detik): ref → SHA diverifikasi, 6 file sumber di-`curl`,
  simbol `KSU`/`KSU_MANUAL_SU`/`KPM` dicek di Kconfig.
- **Gerbang 1** (setelah sync, sebelum compile): `KPROBES`/`EXT4_FS` ada di
  config chain, tidak ada sisa `CONFIG_KSU_MANUAL_HOOK`/`CONFIG_KSU_SUSFS`,
  fragmen config ditulis terakhir.
- **Gerbang 2** (setelah compile): error di `build.log` dikumpulkan semua,
  `.config` final diverifikasi, `kernelsu.o` harus ada, vermagic dicek.

## Cara flash yang benar (WAJIB dibaca — fogos / MBM-3.0)

`fastboot flash boot_a boot-sukisu-nova.img` **selalu gagal** di device ini
(Moto G45 5G / XT2363-9 / `fogos`, ColorOS 17):

```
Sending 'boot_a' (98304 KB)  OKAY
Writing 'boot_a'             (bootloader) Preflash validation failed
FAILED (remote: '')
```

Itu bukan tanda image-nya rusak dan bukan salah workflow ini. Bootloader
Motorola **MBM-3.0** memvalidasi image boot sebelum menulis dan menolak setiap
image non-OEM — termasuk **image yang sedang berjalan**. Hasil uji langsung di
device:

| Uji | Hasil |
|---|---|
| `fastboot flash boot_a` image Nova | `Preflash validation failed` |
| `fastboot flash boot_a` image yang **sedang berjalan** (byte identik) | `Preflash validation failed` |
| `vbmeta_a` di-patch agar hash descriptor `boot` = image Nova, lalu flash `boot_a` | tetap `Preflash validation failed` |
| `fastboot boot` image Nova (RAM, tanpa tulis) | **OK**, kernel Nova jalan |
| `dd` image Nova ke `/dev/block/by-name/boot_a` dari root | **OK**, boot normal |

Catatan: `vbmeta_a` device ini sudah `flags=3` (dm-verity & AVB verification
disabled) dan descriptor `HASH boot`-nya cocok dengan `boot.img` ROM, jadi teori
"cukup patch vbmeta" tidak menyelesaikan masalah di MBM-3.0 Qualcomm ini.

### Langkah 1 — uji dulu tanpa menulis apa pun

```sh
adb devices                 # harus "device"; USB debugging + izinkan di HP
adb reboot bootloader
fastboot boot boot-sukisu-nova.img
```

`fastboot boot` hanya mengirim image ke RAM: kalau kernel bermasalah, cukup
reboot dan flash tidak tersentuh sama sekali. Setelah device hidup, verifikasi:

```sh
adb shell cat /proc/version                    # harus memuat tanggal build image ini
adb shell id                                   # uid=0(root), context u:r:ksu:s0
adb shell dmesg | grep -i "KernelSU: welcome"  # "package name com.sukisu.nova"
```

Boot dari RAM **langsung memberi root** (allowlist shell tersimpan di
`/data/adb/ksu`), jadi langkah `dd` di bawah tetap bisa dilakukan walaupun
`boot_a` masih berisi image stock yang belum di-root.

### Langkah 2 — tulis permanen ke `boot_a` lewat root (bukan fastboot)

```sh
adb push boot-sukisu-nova.img /data/local/tmp/nova.img
adb shell sha256sum /data/local/tmp/nova.img             # harus sama dengan sha256 di PC
adb shell dd if=/data/local/tmp/nova.img of=/dev/block/by-name/boot_a bs=4096 conv=fsync
adb shell dd if=/dev/block/by-name/boot_a | sha256sum   # readback HARUS sama
adb shell rm -f /data/local/tmp/nova.img
adb reboot
```

Kalau readback SHA berbeda, **jangan reboot** — ulangi `dd` dulu.

### Langkah 3 — manager yang benar

Kernel ini hanya mengenali package **`com.sukisu.nova`** (tidak ada
`CONFIG_KSU_MULTI_MANAGER_SUPPORT`). Pasang
`SukiSU_Nova_v3.0.0_35000-arm64-v8a-release.apk` dari release `v3.0.0`
SukiSU-Nova. Manager lain (mis. ReSukiSU `com.resukisu.resukisu`) tidak akan
dikenali kernel ini dan boleh di-uninstall.

## Rollback

Simpan backup partisi boot sebelum menulis apa pun:

```sh
adb shell dd if=/dev/block/by-name/boot_a of=/data/local/tmp/boot_a-backup.img
adb pull /data/local/tmp/boot_a-backup.img
```

Kembalikan (butuh root; kalau device tidak bisa boot lihat bagian bawah):

```sh
adb push boot_a-backup.img /data/local/tmp/rb.img
adb shell dd if=/data/local/tmp/rb.img of=/dev/block/by-name/boot_a bs=4096 conv=fsync
adb shell dd if=/dev/block/by-name/boot_a | sha256sum   # cocokkan dengan backup
adb reboot
```

Kalau device tidak bisa boot dan `adb` tidak tersedia:

1. Masuk bootloader (Volume Down + Power), lalu flash balik image **OEM** dari
   ROM: `fastboot flash boot_a boot.img` — image resmi ROM lolos preflash
   validation, image custom tidak.
2. Atau jalankan flasher ROM ColorOS (`flash_windows.bat`, pilih boot stock).
3. **Jangan** `fastboot set_active b`: pada device ini `boot_b` berisi kernel
   5.4.302 milik device lain, bukan cadangan yang sah.

## Input workflow

| Input | Default | Keterangan |
|---|---|---|
| `nova_ref` | `v3.0.0` | tag/branch SukiSU-Nova |
| `nova_sha` | `c60f21…` | pin commit; mismatch = gagal dalam hitungan detik |

Perkiraan: repo sync ~10 GB, compile ~1,5–3 jam. Timeout 355 menit.
