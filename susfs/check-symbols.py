#!/usr/bin/env python3
"""Gate statik SUSFS: setiap simbol yang dideklarasikan `extern` oleh tree kernel
hasil patch harus punya definisi di salah satu dari:

  * tree kernel itu sendiri (fs/susfs.c dll),
  * source SukiSU-Nova ($KSU_DIR/kernel),
  * compat layer (extension/susfs_nova_compat.c).

Dipakai sebelum compile supaya kegagalan "undefined symbol" ketahuan cepat.

  python3 susfs/check-symbols.py --kernel DIR --ksu DIR
"""
import argparse
import re
import sys
from pathlib import Path

SKIP_DIRS = {".git", "Documentation", "tools", "scripts", "samples"}


def externs_from_patch(patch: Path):
    """Hanya extern yang DITAMBAHKAN patch SUSFS (baris '+'), bukan extern
    bawaan kernel seperti sysctl_perf_event_paranoid."""
    found = {}
    cur = ""
    for raw in patch.read_text(errors="ignore").splitlines():
        if raw.startswith("+++ b/"):
            cur = raw[6:]
            continue
        if not raw.startswith("+") or raw.startswith("+++"):
            continue
        line = raw[1:]
        for m in EXTERN_RE.finditer(line):
            name = m.group(1)
            if name in NOT_A_SYMBOL:
                continue
            found.setdefault(name, cur)
    return found


def sources(root: Path):
    for p in root.rglob("*"):
        if p.suffix not in (".c", ".h"):
            continue
        if any(part in SKIP_DIRS for part in p.parts):
            continue
        yield p


EXTERN_RE = re.compile(r"\bextern\b[^;{}]*?([A-Za-z_]\w*)\s*(\(|;)", re.S)


def externs(files):
    found = {}
    for f in files:
        text = f.read_text(errors="ignore")
        for m in EXTERN_RE.finditer(text):
            name = m.group(1)
            if name in NOT_A_SYMBOL:
                continue
            found.setdefault(name, str(f))
    return found


ATTR_RE = re.compile(
    r"__attribute__\s*\(\([^)]*\)\)|"
    r"(?:__maybe_unused|__read_mostly|__cold|__hot|__init|__exit|__user|"
    r"__iomem|__rcu|__percpu|__must_check|noinline|inline|extern)"
)

# token yang bukan nama simbol (atribut/qualifier)
NOT_A_SYMBOL = {
    "__attribute__", "__read_mostly", "__maybe_unused", "__cold", "__hot",
    "__init", "__exit", "__user", "__iomem", "__rcu", "__percpu",
    "noinline", "inline", "extern", "const", "volatile", "struct", "union",
    "enum", "void", "int", "bool", "long", "char", "unsigned", "signed",
}


def is_defined(name, files):
    # deklarasi fungsi/variabel level-atas, DEFINE_STATIC_KEY*, EXPORT
    pat = re.compile(
        r"(?:static\s+|inline\s+|const\s+|volatile\s+|unsigned\s+|signed\s+)*"
        r"[A-Za-z_][\w \t\*]*\b" + re.escape(name) + r"\b\s*(?:\(|=|;)",
    )
    key = re.compile(r"DEFINE_(?:STATIC_KEY\w*|SRCU|MUTEX)\s*\(\s*" + re.escape(name) + r"\s*\)")
    for f in files:
        text = f.read_text(errors="ignore")
        if key.search(text):
            return True
        for line in text.splitlines():
            if line.lstrip().startswith(("extern", "return", "/*", "*")):
                continue
            if pat.match(ATTR_RE.sub("", line).strip()):
                return True
    return False


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--kernel", required=True)
    ap.add_argument("--ksu", required=True)
    ap.add_argument("--patch", help="patch SUSFS; bila diberi, hanya extern dari patch yang dicek")
    args = ap.parse_args()

    kroot, sroot = Path(args.kernel), Path(args.ksu)
    # Nova bisa terpasang sebagai KSU_DIR/kernel atau langsung di KSU_DIR.
    if (sroot / "kernel" / "Kbuild").is_file():
        sroot = sroot / "kernel"
    compat = sroot / "extension/susfs_nova_compat.c"

    kfiles = list(sources(kroot))
    sfiles = list(sources(sroot))

    decl = externs_from_patch(Path(args.patch)) if args.patch else externs(kfiles)
    missing = sorted(
        (n, where) for n, where in decl.items()
        if not is_defined(n, kfiles) and not is_defined(n, sfiles)
    )

    print(f"extern dideklarasikan : {len(decl)}")
    print(f"tanpa definisi        : {len(missing)}")
    for name, where in missing:
        print(f"  MISSING {name:<46} (dideklarasikan di {where})")

    if not compat.exists():
        print(f"  peringatan: compat layer tidak ditemukan di {compat}")
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
