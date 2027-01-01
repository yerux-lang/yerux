#!/usr/bin/env python3
"""Structural check of a PE32+ file written by `yerux build --native --target windows` (no Windows needed).

  python3 tests/pe_check.py [--selfhost-stage1] prog.exe

The stage-one variant checks the selfhost section layout and imports. Full unwind tables are a later milestone.

Checks: ASLR flags (DYNAMIC_BASE | HIGH_ENTROPY_VA | NX_COMPAT) and a base relocation directory; an exception
directory (.pdata) whose RUNTIME_FUNCTION entries are sorted, inside .text and non-overlapping, each pointing at a
well-formed UNWIND_INFO in .xdata (version 1, codes within the prologue, frame register rbp when there are codes);
and that .text holds no `movabs reg, <image address>` (the old fixed-base heap-state loads).
Exit 0 and one summary line, or exit 1 with the reason.
"""
import argparse
import struct
import sys

def fail(msg):
    print("pe_check: FAIL: " + msg)
    sys.exit(1)

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--selfhost-stage1", action="store_true")
parser.add_argument("image")
args = parser.parse_args()
with open(args.image, "rb") as image:
    d = image.read()
if d[:2] != b"MZ":
    fail("no MZ header")
pe = struct.unpack_from("<I", d, 0x3C)[0]
if d[pe:pe + 4] != b"PE\0\0":
    fail("no PE signature")
machine, nsec = struct.unpack_from("<HH", d, pe + 4)
if machine != 0x8664:
    fail("not AMD64")
opt = pe + 24
if struct.unpack_from("<H", d, opt)[0] != 0x20B:
    fail("not PE32+")
image_base = struct.unpack_from("<Q", d, opt + 24)[0]
dllchar = struct.unpack_from("<H", d, opt + 70)[0]
for bit, name in ((0x40, "DYNAMIC_BASE"), (0x20, "HIGH_ENTROPY_VA"), (0x100, "NX_COMPAT")):
    if not dllchar & bit:
        fail(name + " not set (DllCharacteristics=%#x)" % dllchar)
coff_chars = struct.unpack_from("<H", d, pe + 22)[0]
if coff_chars & 1:
    fail("RELOCS_STRIPPED is set")
dd = opt + 112
def ddir(i):
    return struct.unpack_from("<II", d, dd + 8 * i)
secs = {}
section_flags = {}
off = opt + struct.unpack_from("<H", d, pe + 20)[0]
for i in range(nsec):
    s = d[off + 40 * i: off + 40 * i + 40]
    name = s[:8].rstrip(b"\0").decode()
    vsize, rva, rawsz, rawptr = struct.unpack_from("<IIII", s, 8)
    secs[name] = (rva, vsize, rawptr, rawsz)
    section_flags[name] = struct.unpack_from("<I", s, 36)[0]
needed = (".text", ".rdata", ".idata", ".data", ".reloc") if args.selfhost_stage1 else (".text", ".pdata", ".xdata", ".reloc")
for need in needed:
    if need not in secs:
        fail("missing section " + need)
def rva_off(rva):
    for (r, v, p, sz) in secs.values():
        if r <= rva < r + max(v, sz):
            return p + rva - r
    fail("RVA %#x is in no section" % rva)
rel_rva, rel_size = ddir(5)
if rel_rva != secs[".reloc"][0] or rel_size < 8:
    fail("base relocation directory missing")
blk = rva_off(rel_rva)
if struct.unpack_from("<I", d, blk + 4)[0] < 8:
    fail("bad relocation block")
t_rva, t_vsize, t_ptr, t_raw = secs[".text"]
if args.selfhost_stage1:
    section_align, file_align = struct.unpack_from("<II", d, opt + 32)
    if (section_align, file_align) != (4096, 512):
        fail("unexpected section/file alignment")
    if struct.unpack_from("<H", d, opt + 68)[0] != 3:
        fail("not a console subsystem")
    entry = struct.unpack_from("<I", d, opt + 16)[0]
    if not t_rva <= entry < t_rva + t_vsize:
        fail("entry point outside .text")
    perms = {".text": 0x60000000, ".rdata": 0x40000000, ".idata": 0xC0000000,
             ".data": 0xC0000000, ".reloc": 0x40000000, ".rsrc": 0x40000000}
    last_rva, last_raw = 0, struct.unpack_from("<I", d, opt + 60)[0]
    for name, (rva, size, raw, raw_size) in secs.items():
        if rva % section_align or rva < last_rva or section_flags[name] & 0xE0000000 != perms.get(name):
            fail("invalid section address or permissions for " + name)
        last_rva = rva + max(size, raw_size)
        if raw_size:
            if raw % file_align or raw_size % file_align or raw < last_raw or raw + raw_size > len(d):
                fail("invalid raw file range for " + name)
            last_raw = raw + raw_size
        elif raw or name != ".data":
            fail("unexpected section without file bytes")
    idata, idata_size, _, _ = secs[".idata"]
    imports, import_size = ddir(1)
    iat, iat_size = ddir(12)
    if not (imports == idata and import_size >= 40 and import_size % 20 == 0 and
            imports + import_size <= iat < iat + iat_size <= idata + idata_size):
        fail("invalid import or IAT directory")
    def import_name(rva):
        if not idata <= rva < idata + idata_size:
            fail("import name outside .idata")
        start = rva_off(rva)
        end = d.find(b"\0", start, rva_off(idata + idata_size - 1) + 1)
        if end <= start:
            fail("missing or empty import name")
        return d[start:end].decode("ascii")
    libraries = {}
    for at in range(0, import_size, 20):
        lookup, timestamp, chain, dll_rva, first = struct.unpack_from("<5I", d, rva_off(imports + at))
        if at == import_size - 20:
            if any((lookup, timestamp, chain, dll_rva, first)):
                fail("import descriptors must be null-terminated")
            break
        dll = import_name(dll_rva).lower()
        if dll in libraries:
            fail("duplicate import library")
        names = set()
        while True:
            if not (iat + iat_size <= lookup <= idata + idata_size - 8 and iat <= first <= iat + iat_size - 8):
                fail("import thunk outside its table")
            name_rva = struct.unpack_from("<Q", d, rva_off(lookup))[0]
            if name_rva != struct.unpack_from("<Q", d, rva_off(first))[0]:
                fail("IAT does not match the lookup table")
            if not name_rva:
                break
            names.add(import_name(name_rva + 2))
            lookup += 8
            first += 8
        libraries[dll] = names
    required = {"ExitProcess", "GetStdHandle", "WriteFile", "GetProcessHeap", "HeapAlloc", "HeapFree"}
    if not required <= libraries.get("kernel32.dll", set()):
        fail("missing Kernel32 imports")
    if set(libraries) - {"kernel32.dll", "shell32.dll", "api-ms-win-core-synch-l1-2-0.dll", "ws2_32.dll", "bcrypt.dll", "ntdll.dll"}:
        fail("unexpected runtime DLL")
    if libraries.get("api-ms-win-core-synch-l1-2-0.dll") != {
        "WaitOnAddress", "WakeByAddressSingle", "WakeByAddressAll",
    }:
        fail("missing synchronization imports")
    if "shell32.dll" in libraries and libraries["shell32.dll"] != {"CommandLineToArgvW"}:
        fail("unexpected Shell32 imports")
else:
    pd_rva, pd_size = ddir(3)
    if pd_rva != secs[".pdata"][0] or pd_size == 0 or pd_size % 12:
        fail("exception directory missing or misaligned")
    x_rva, x_vsize, _, _ = secs[".xdata"]
    n = pd_size // 12
    last_end = 0
    framed = 0
    for i in range(n):
        b, e, u = struct.unpack_from("<III", d, rva_off(pd_rva) + 12 * i)
        if not (t_rva <= b < e <= t_rva + t_vsize):
            fail("entry %d outside .text: %#x-%#x" % (i, b, e))
        if b < last_end:
            fail("entry %d overlaps or is unsorted" % i)
        last_end = e
        if not (x_rva <= u < x_rva + x_vsize) or u % 4:
            fail("entry %d: unwind info %#x outside .xdata or unaligned" % (i, u))
        o = rva_off(u)
        ver_flags, prolog, ncodes, frame = d[o], d[o + 1], d[o + 2], d[o + 3]
        if ver_flags != 1:
            fail("entry %d: unwind version/flags %#x" % (i, ver_flags))
        if ncodes == 0:
            if prolog or frame:
                fail("entry %d: frameless info with a prologue or frame register" % i)
            continue
        framed += 1
        if frame & 0xF != 5:
            fail("entry %d: frame register is not rbp" % i)
        k, ops = 0, []
        while k < ncodes:
            off_in_prolog, ob = d[o + 4 + 2 * k], d[o + 5 + 2 * k]
            op, info = ob & 0xF, ob >> 4
            if off_in_prolog > prolog:
                fail("entry %d: code offset %d beyond the prologue (%d)" % (i, off_in_prolog, prolog))
            ops.append(op)
            k += {1: 3 if info else 2}.get(op, 1)
        if ops[-2:] != [3, 0]:
            fail("entry %d: expected SET_FPREG then PUSH_NONVOL last, got %s" % (i, ops))
# absolute heap-state loads of the old fixed-base scheme: movabs r, 0x14xxxxxxx
text = d[t_ptr:t_ptr + t_raw]
for k in range(len(text) - 10):
    if text[k] in (0x48, 0x49) and 0xB8 <= text[k + 1] <= 0xBF and struct.unpack_from("<Q", text, k + 2)[0] >> 32 == image_base >> 32:
        fail("absolute address (movabs %#x) in .text at +%#x" % (struct.unpack_from("<Q", text, k + 2)[0], k))
if args.selfhost_stage1:
    print("pe_check: selfhost PE32+ layout and imports ok, %d bytes" % len(d))
else:
    print("pe_check: ok: %d functions (%d framed), DYNAMIC_BASE+HIGH_ENTROPY_VA+NX_COMPAT, empty .reloc, %d bytes" % (n, framed, len(d)))
