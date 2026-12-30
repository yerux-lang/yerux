#!/usr/bin/env python3
"""Check a Mach-O arm64 executable written by `yerux build --target macos-arm64`, without macOS.

Usage: macho_check.py FILE

It reads the file with its own parser: layout, load commands, imports and ad-hoc signature. tests/macho_run.py runs
the code under an emulator; only the CI job on a macOS runner is an execution on macOS.
"""
import hashlib
import struct
import sys

PAGE = 0x4000
BASE = 0x100000000


def fail(message):
    sys.exit("macho_check: " + message)


def check(condition, message):
    if not condition:
        fail(message)


def cstring(data, at):
    return data[at:data.index(b"\0", at)].decode()


def uleb(data, at):
    value = shift = 0
    while True:
        byte = data[at]
        at += 1
        value |= (byte & 0x7F) << shift
        shift += 7
        if byte < 0x80:
            return value, at


def parse(data):
    magic, cpu, sub, kind, count, size, flags, _ = struct.unpack_from("<8I", data)
    check(magic == 0xFEEDFACF, "magic")
    check((cpu, sub, kind) == (0x0100000C, 0, 2), "not an arm64 executable")
    check(flags == 0x200085, "flags %#x" % flags)
    commands, at = {}, 32
    segments = []
    for _ in range(count):
        command, length = struct.unpack_from("<2I", data, at)
        check(length % 8 == 0 and length >= 8, "size of load command %#x" % command)
        body = data[at:at + length]
        if command == 0x19:
            name = body[8:24].rstrip(b"\0").decode()
            vm, vmsize, off, filesize, maxp, initp, nsects, _f = struct.unpack_from("<4Q4I", body, 24)
            check(length == 72 + 80 * nsects, name + ": command size")
            sections = []
            for k in range(nsects):
                s = body[72 + 80 * k:152 + 80 * k]
                addr, ssize, soff, salign = struct.unpack_from("<2Q2I", s, 32)
                sflags, reserved1 = struct.unpack_from("<2I", s, 64)
                sname = s[:16].rstrip(b"\0").decode()
                check(s[16:32].rstrip(b"\0").decode() == name, sname + ": segment name")
                check(vm <= addr and addr + ssize <= vm + vmsize, sname + ": outside its segment")
                check(sflags == 1 or off <= soff and soff + ssize <= off + filesize and addr - vm == soff - off, sname + ": offset")
                check(addr % (1 << salign) == 0, sname + ": alignment")
                sections.append((sname, addr, ssize, soff, sflags, reserved1))
            segments.append((name, vm, vmsize, off, filesize, maxp, initp, sections))
        else:
            # one LC_LOAD_DYLIB per library: the first, libSystem, is the one kept
            check(command not in commands or command == 0xC, "load command %#x twice" % command)
            commands.setdefault(command, body)
        at += length
    check(at == 32 + size, "sizeofcmds")
    first_content = min(s[3] for seg in segments for s in seg[7] if s[4] != 1)
    check(at <= first_content, "load commands overlap the first section")
    return segments, commands


def layout(data, segments):
    names = [s[0] for s in segments]
    check(names == ["__PAGEZERO", "__TEXT", "__DATA", "__LINKEDIT"], "segments %s" % names)
    zero, text, store, linkedit = segments
    check(zero[1:7] == (0, BASE, 0, 0, 0, 0), "__PAGEZERO")
    check(text[1] == BASE and text[3] == 0 and text[6] == 5, "__TEXT")
    check(store[6] == 3 and linkedit[6] == 1, "protections")
    end_vm, end_file = BASE, 0
    for name, vm, vmsize, off, filesize, maxp, initp, _ in segments[1:]:
        check(vm % PAGE == 0 and off % PAGE == 0 and vmsize % PAGE == 0, name + ": not page aligned")
        check(vm == end_vm and off == end_file, name + ": gap or overlap")
        check(filesize <= vmsize and maxp == initp, name + ": sizes")
        end_vm, end_file = vm + vmsize, off + filesize
    check(end_file == len(data), "__LINKEDIT does not end with the file")


def imports(data, segments, commands):
    for command in (0x80000022, 0x2, 0xB, 0xE, 0x1B, 0x32, 0x80000028, 0xC, 0x1D):
        check(command in commands, "no load command %#x" % command)
    check(cstring(commands[0xE], struct.unpack_from("<I", commands[0xE], 8)[0]) == "/usr/lib/dyld", "dynamic linker")
    library = commands[0xC]
    check(cstring(library, struct.unpack_from("<I", library, 8)[0]) == "/usr/lib/libSystem.B.dylib", "libSystem")
    check(struct.unpack_from("<2I", commands[0x32], 8) == (1, 0x000B0000), "platform macOS 11.0")
    info = struct.unpack_from("<10I", commands[0x80000022], 8)
    check(info[0:2] == (0, 0) and info[4:] == (0,) * 6, "only bind opcodes")
    stream = data[info[2]:info[2] + info[3]]
    bound, at, symbol, address, ordinal, kind = {}, 0, None, None, None, None
    while True:
        op, arg = stream[at] & 0xF0, stream[at] & 0x0F
        at += 1
        if op == 0x00:
            break
        if op == 0x10:
            ordinal = arg
        elif op == 0x30:
            check(arg == 0xE, "special library %d" % arg)  # flat lookup, for extern functions
            ordinal = -2
        elif op == 0x40:
            symbol = cstring(stream, at)
            at += len(symbol) + 1
        elif op == 0x50:
            kind = arg
        elif op == 0x70:
            offset, at = uleb(stream, at)
            address = segments[arg][1] + offset
        elif op == 0x90:
            check(ordinal in (1, -2) and kind == 1, "bind of " + symbol)
            bound[address] = symbol
            address += 8
        else:
            fail("unknown bind opcode %#x" % op)
    got = segments[2][7][0]
    check(got[0] == "__got" and got[4] == 6 and got[2] == 8 * len(bound), "__got")
    zeroed = segments[2][7][1]
    check(zeroed[0] == "__bss" and zeroed[4] == 1 and zeroed[1] == segments[2][1] + PAGE, "__bss")
    check(sorted(bound) == [got[1] + 8 * i for i in range(len(bound))], "bound slots are not __got")

    symoff, nsyms, stroff, strsize = struct.unpack_from("<4I", commands[0x2], 8)
    dynamic = struct.unpack_from("<18I", commands[0xB], 8)
    local = dynamic[1]
    check(dynamic[0] == 0 and dynamic[4] == local and dynamic[5] == nsyms - local and dynamic[13] == got[2] // 8,
          "LC_DYSYMTAB")
    names = []
    for i in range(nsyms):
        strx, ntype, sect, desc, value = struct.unpack_from("<IBBHQ", data, symoff + 16 * i)
        if i < local:  # a function of a --debug build
            check((ntype, sect, desc) == (0x0E, 1, 0), "symbol %d" % i)
            check(segments[1][1] <= value < segments[1][1] + segments[1][2], "symbol %d is outside __TEXT" % i)
        else:
            check((ntype, sect, value) == (1, 0, 0) and desc in (0x100, 0xFE00, 0xFE40), "symbol %d" % i)  # 0x40: weak
        check(strx < strsize, "symbol name outside the string table")
        names.append(cstring(data, stroff + strx))
    indirect = struct.unpack_from("<%dI" % dynamic[13], data, dynamic[12])
    check([names[i] for i in indirect] == [bound[a] for a in sorted(bound)], "indirect symbols")
    check({"_write", "_exit", "___error"} <= set(names), "imports %s" % names)
    return bound


def signature(data, segments, commands):
    offset, size = struct.unpack_from("<2I", commands[0x1D], 8)
    check(offset % 16 == 0 and offset + size == len(data), "the signature is not the end of the file")
    magic, length, count, slot, at = struct.unpack_from(">5I", data, offset)
    check((magic, count, slot, at) == (0xFADE0CC0, 1, 0, 20) and length <= size, "superblob")
    directory = data[offset + at:offset + length]
    fields = struct.unpack_from(">9I4BI3IQ3Q", directory)
    (magic, length, version, flags, hashes, identifier, special, slots, limit, hash_size, hash_type, _platform,
     page_bits) = fields[:13]
    check((magic, length, version) == (0xFADE0C02, len(directory), 0x20400), "CodeDirectory")
    check(flags == 0x20002, "not marked ad-hoc")
    check((special, hash_size, hash_type, page_bits) == (0, 32, 2, 12), "hash parameters")
    check(limit == offset and slots == (limit + 4095) // 4096, "code limit")
    check(identifier == 88 and hashes == identifier + len(cstring(directory, identifier)) + 1, "identifier")
    check(length == hashes + 32 * slots, "CodeDirectory length")
    base, text_limit, text_flags = fields[-3:]
    check((base, text_limit, text_flags) == (0, segments[1][4], 1), "executable segment")
    for i in range(slots):
        block = data[i * 4096:min((i + 1) * 4096, limit)]
        check(directory[hashes + 32 * i:hashes + 32 * i + 32] == hashlib.sha256(block).digest(),
              "hash of block %d" % i)


def main():
    data = open(sys.argv[1], "rb").read()
    segments, commands = parse(data)
    layout(data, segments)
    imports(data, segments, commands)
    signature(data, segments, commands)


if __name__ == "__main__":
    main()
