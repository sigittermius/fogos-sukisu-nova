# SukiSU-Nova root-only untuk fogos — catatan build

Workflow baru: `.github/workflows/build-sukisu-nova.yml`
Workflow lama `build-bakasu.yml` **tidak diubah** dan tetap bisa dipakai.

## Varian ini

- Sumber root: **SukiSU-Nova `v3.0.0`**, commit pin
  `c60f21b9e00e35e898f8d21e0612465b76b9beec`
- Config: `CONFIG_KSU=y`, `CONFIG_KSU_MANUAL_SU=y`, `CONFIG_KPM=y`
- **KernelPatch (`kpimg`) di-inject ke `Image`** (`kptools -p -s 123`) supaya
  KPM benar-benar aktif saat runtime; tanpa itu manager menampilkan KPM
  "Unsupported" walau `CONFIG_KPM=y`
- Tanpa SUSFS, tanpa `CONFIG_KSU_MANUAL_HOOK`
- Hook memakai kprobes/LSM bawaan Nova (`CONFIG_KPROBES`, `CONFIG_EXT4_FS`)
- Output: `boot-sukisu-nova.img` (artifact `fogos-sukisu-nova`), kernel
  di-pad otomatis bila lebih kecil dari kernel OEM (dengan KPM kernel justru
  sedikit lebih besar — tetap lolos) → **bisa di-flash lewat fastboot**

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
  `.config` final diverifikasi (`KSU`, `MANUAL_SU`, `KPM`, `KALLSYMS_ALL`),
  `drivers/kernelsu/built-in.a` tidak kosong, simbol `kernelsu_init` ada di
  `vmlinux`, lalu `kpimg` di-inject ke `Image` dan vermagic dicek pada image final.

## Cara flash (WAJIB dibaca — fogos / MBM-3.0)

### Ringkas

Image build ini **bisa di-flash normal lewat fastboot**. Tidak perlu trik apa
pun, asalkan satu syarat terpenuhi:

> **ukuran kernel di dalam image harus ≥ ukuran kernel OEM** —
> `34.777.600` byte pada `boot.img` ROM fogos.

Workflow sudah mem-pad kernel otomatis kalau hasil build lebih kecil, jadi:

```sh
fastboot flash boot boot-sukisu-nova.img     # "boot" = boot_a (slot aktif)
fastboot reboot
```

Kalau image dibuat **tanpa padding** (kernel build kita 34.580.992 byte),
MBM-3.0 menolak di tahap tulis:

```
Sending 'boot_a' (98304 KB)  OKAY
Writing 'boot_a'             (bootloader) Preflash validation failed
FAILED (remote: '')
```

### Kenapa: hasil uji sistematis di XT2363-9 (fogos, ColorOS 17)

| Uji | Hasil |
|---|---|
| kernel 34.580.992 (build kita, tanpa padding) | ❌ `Preflash validation failed` |
| kernel di-pad 34.777.600 (= kernel OEM) | ✅ OK, boot normal |
| kernel di-pad 35.210.080 (= kernel `boot-folkpatch.img`) | ✅ OK, boot normal |
| `boot-folkpatch.img` bawaan ROM (kernel 35.210.080) | ✅ OK |
| image OEM `boot.img` dari ROM (kernel 34.777.600) | ✅ OK |
| `fastboot flash boot` vs `flash boot_a` / `flash boot_b` | sama saja; `boot` dipetakan ke slot aktif |
| `fastboot boot` (RAM, tanpa tulis) | ✅ selalu OK |

Yang **bukan** penyebabnya (semua sudah diuji):

- **Bukan slot**: di `boot_b` (slot mati) image ROM lolos, image kita tanpa
  padding tetap ditolak.
- **Bukan container image**: header v4, ramdisk, posisi vbmeta, dan footer AVB
  byte-identik antara image yang lolos dan yang ditolak — repack silang
  (container A + kernel B) menghasilkan file yang **sama persis** dengan
  image asal kernel B, hanya payload kernel yang berbeda.
- **Bukan AVB/verifikasi**: `vbmeta_a` device sudah `flags=3` (dm-verity &
  verification disabled), dan mem-patch hash descriptor `boot` di `vbmeta_a`
  agar cocok dengan image kita **tidak** menolong.

Kesimpulan: MBM-3.0 membandingkan ukuran kernel image dengan kernel OEM
sebelum menulis; image yang kernelnya lebih kecil dianggap tidak sah.

### Padding otomatis (step "Repack boot.img with the new kernel")

Step repack membaca `kernel_size` dari `boot.img` stock, lalu mem-pad
`prebuilt/FOGOS/6.1/Image` dengan byte nol kalau hasil build lebih kecil.
Padding nol di belakang kernel tidak memengaruhi boot — sudah diuji di device:
kernel Nova versi padded boot normal, 307 modul vendor termuat, Wi-Fi hidup.

Dengan KernelPatch (KPM), kernel justru tumbuh ~296 KB melewati ukuran OEM.
MBM-3.0 hanya menolak image yang kernelnya **lebih kecil** dari OEM (34.580.992
ditolak; 34.777.600 dan 35.210.080 lolos), jadi build dengan KPM tetap bisa
di-flash normal. Langkah repack gagal keras kalau `kernel_size` di bawah OEM.

### Langkah untuk pengguna / untuk dibagikan

```sh
adb reboot bootloader
fastboot devices
fastboot flash boot boot-sukisu-nova.img
fastboot reboot
```

Uji dulu tanpa menulis (opsional tapi disarankan):

```sh
fastboot boot boot-sukisu-nova.img
adb shell cat /proc/version                    # tanggal build image ini
adb shell id                                   # uid=0(root), context u:r:ksu:s0
adb shell dmesg | grep -i "KernelSU: welcome"  # "package name com.sukisu.nova"
```

### Cadangan: menulis tanpa fastboot (kalau validasi tetap menolak)

Butuh root (boot dari RAM sudah memberi root). Ini juga cara yang dipakai
sebelum aturan padding ditemukan:

```sh
adb push boot-sukisu-nova.img /data/local/tmp/nova.img
adb shell sha256sum /data/local/tmp/nova.img             # harus sama dengan sha256 di PC
adb shell dd if=/data/local/tmp/nova.img of=/dev/block/by-name/boot_a bs=4096 conv=fsync
adb shell dd if=/dev/block/by-name/boot_a | sha256sum   # readback HARUS sama
adb shell rm -f /data/local/tmp/nova.img
adb reboot
```

Kalau readback SHA berbeda, **jangan reboot** — ulangi `dd` dulu.

### Manager yang benar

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

**Lewat fastboot** (butuh image yang kernelnya ≥ ukuran kernel OEM):

```sh
fastboot flash boot boot-bakasu-fastboot.img   # kernel BakaSU/ReSukiSU, sudah di-pad
fastboot reboot
```

atau image OEM dari ROM (`boot.img`, kernel 34.777.600 → lolos validasi).

**Lewat root/dd** (selalu bisa, termasuk untuk image tanpa padding):

```sh
adb push boot_a-backup.img /data/local/tmp/rb.img
adb shell dd if=/data/local/tmp/rb.img of=/dev/block/by-name/boot_a bs=4096 conv=fsync
adb shell dd if=/dev/block/by-name/boot_a | sha256sum   # cocokkan dengan backup
adb reboot
```

Kalau device tidak bisa boot dan `adb` tidak tersedia:

1. Masuk bootloader (Volume Down + Power), lalu `fastboot flash boot boot.img`
   (image OEM dari ROM ColorOS) atau jalankan `flash_windows.bat` dan pilih
   boot stock.
2. **Jangan** `fastboot set_active b`: pada unit ini `boot_b` pernah berisi
   kernel 5.4.302 milik device lain, bukan cadangan yang sah.

## Input workflow

| Input | Default | Keterangan |
|---|---|---|
| `nova_ref` | `v3.0.0` | tag/branch SukiSU-Nova |
| `nova_sha` | `c60f21…` | pin commit; mismatch = gagal dalam hitungan detik |

Perkiraan: repo sync ~10 GB, compile ~1,5–3 jam. Timeout 355 menit.
