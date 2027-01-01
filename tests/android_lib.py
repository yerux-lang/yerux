#!/usr/bin/env python3
"""Reads a library built with `--target android-arm64` the way a loader does, and runs it.

usage: python3 tests/android_lib.py libyerux.so [EXPECTED_STDOUT EXPECTED_STDERR EXPECTED_STATUS]
Without expectations it prints the libraries and the functions the library imports.
The export is found through the hash table of the dynamic segment. With unicorn installed, and an expected output, the
segments are mapped at an arbitrary address and the export is called as the system calls it."""
import struct
import sys

PAGE = 16384
# what every library imports for itself, after the externs of the program
RUNTIME = ["__android_log_write", "pthread_create", "pthread_join", "pthread_attr_init", "pthread_attr_setstacksize",
           "pthread_detach", "ANativeActivity_finish", "ALooper_pollOnce"]
# and for a program with callbacks, after its own externs
KEYS = ["pthread_key_create", "pthread_getspecific", "pthread_setspecific"]


def fail(message):
    print("FAIL " + message)
    sys.exit(1)


def read(path):
    data = open(path, "rb").read()
    if data[:6] != b"\x7fELF\x02\x01" or struct.unpack_from("<HH", data, 16) != (3, 183):
        fail("not an AArch64 shared library")
    phoff, shoff = struct.unpack_from("<QQ", data, 32)
    phentsize, phnum, shentsize, shnum, shstrndx = struct.unpack_from("<HHHHH", data, 54)
    segments = [struct.unpack_from("<IIQQQQQQ", data, phoff + i * phentsize) for i in range(phnum)]
    sections = [struct.unpack_from("<IIQQQQIIQQ", data, shoff + i * shentsize) for i in range(shnum)]
    if shentsize != 64 or not 0 < shstrndx < shnum:
        fail("section table")
    loads = [s for s in segments if s[0] == 1]
    for _, flags, offset, address, _, size, memory, alignment in loads:
        if alignment != PAGE or (address - offset) % PAGE or size > memory:
            fail("a segment not aligned to 16 KiB pages")
        if flags & 3 == 3:
            fail("a segment both writable and executable")
    dynamic = [s for s in segments if s[0] == 2]
    if len(dynamic) != 1:
        fail("one dynamic segment")
    table = {}
    needed = []
    for at in range(dynamic[0][2], dynamic[0][2] + dynamic[0][5], 16):
        tag, value = struct.unpack_from("<QQ", data, at)
        if tag == 0:
            break
        if tag == 1:
            needed.append(value)
        table[tag] = value
    # SONAME, HASH, STRTAB, SYMTAB, STRSZ
    for tag in (14, 4, 5, 6, 10):
        if tag not in table:
            fail("no dynamic entry %d" % tag)
    # the loader compares the dynamic section with the dynamic segment, and its string table with DT_STRTAB
    declared = [s for s in sections if s[1] == 6]
    if len(declared) != 1 or declared[0][3] != dynamic[0][3] or sections[declared[0][6]][3] != table[5]:
        fail("the .dynamic section disagrees with the dynamic segment")

    def name(at):
        start = table[5] + at
        return data[start:data.index(b"\0", start)].decode()

    def symbol(i):
        return struct.unpack_from("<IBBHQQ", data, table[6] + 24 * i)

    nbucket, nchain = struct.unpack_from("<II", data, table[4])
    chain = table[4] + 8 + 4 * nbucket
    exported = {}
    i = struct.unpack_from("<I", data, table[4] + 8)[0] if nbucket == 1 else fail("one bucket")
    while i:
        st_name, info, _, section, value, size = symbol(i)
        if section:
            exported[name(st_name)] = (value, size, info)
        i = struct.unpack_from("<I", data, chain + 4 * i)[0]
    if list(exported) != ["ANativeActivity_onCreate"]:
        fail("exports: %s" % list(exported))
    entry, size, info = exported["ANativeActivity_onCreate"]
    if info != 0x12 or size == 0:
        fail("the export is not a global function")
    imports = {}
    for at in range(table[7], table[7] + table.get(8, 0), 24):
        slot, kind, _ = struct.unpack_from("<QQq", data, at)
        if kind & 0xFFFFFFFF != 1025:
            fail("a relocation that is not GLOB_DAT")
        imports[slot] = name(symbol(kind >> 32)[0])
    return data, loads, entry, imports, [name(n) for n in needed]


def run(data, loads, entry, imports):
    """Calls the export. Returns (what the program wrote to fd 1, logged lines, exit status or None on return)."""
    from unicorn import Uc, UcError, UC_ARCH_ARM64, UC_MODE_ARM, UC_HOOK_INTR
    from unicorn import arm64_const as A

    base, stack, heap, host = 0x7100000000, 0x7F0000000, 0x20000000, 0x30000000
    back = host + 0xFF0
    mu = Uc(UC_ARCH_ARM64, UC_MODE_ARM)
    for _, flags, offset, address, _, size, memory, _ in loads:
        start = base + address // PAGE * PAGE
        mu.mem_map(start, (base + address + memory - start + PAGE - 1) // PAGE * PAGE,
                   (1 if flags & 4 else 0) | (2 if flags & 2 else 0) | (4 if flags & 1 else 0))
        mu.mem_write(base + address, data[offset:offset + size])
    mu.mem_map(stack, 0x800000)
    mu.mem_map(host, 0x1000)
    # the activity the system would pass: only its internalDataPath, the fifth word, is read
    activity = host + 0x1000
    mu.mem_map(activity, 0x1000)
    mu.mem_write(activity, struct.pack("<Q", activity + 0x200))
    mu.mem_write(activity + 32, struct.pack("<Q", activity + 0x100))
    mu.mem_write(activity + 0x100, b"/data/user/0/app/files\0")
    for i, slot in enumerate(imports):
        # each import is a `ret` that the hook below recognises
        mu.mem_write(host + 4 * i, struct.pack("<I", 0xD65F03C0))
        mu.mem_write(base + slot, struct.pack("<Q", host + 4 * i))
    out, logged, status, top = [], [], [None], [heap]
    finished, directory, slept = [], [], []
    names = list(imports.values())
    # threads run to their end when they are started: `resume` is where their return goes
    resume, returns = host + 0xF00, []
    # the thread the code is on (the process and the system's thread are 100), and the values of the keys
    threads, keys, polled = [100], {}, []
    mu.mem_write(resume, struct.pack("<I", 0xD65F03C0))

    def code(_mu, address, _size, _user):
        if address == resume:
            mu.reg_write(A.UC_ARM64_REG_X0, 0)
            mu.reg_write(A.UC_ARM64_REG_PC, returns.pop())
            threads.pop()
            return
        i = (address - host) // 4
        if not 0 <= i < len(names):
            return
        if names[i] == "pthread_create":
            handle, body, argument = (mu.reg_read(getattr(A, "UC_ARM64_REG_X%d" % r)) for r in (0, 2, 3))
            mu.mem_write(handle, struct.pack("<Q", 1))
            returns.append(mu.reg_read(A.UC_ARM64_REG_LR))
            threads.append(100 + len(returns) + len(logged))
            mu.reg_write(A.UC_ARM64_REG_X0, argument)
            mu.reg_write(A.UC_ARM64_REG_LR, resume)
            mu.reg_write(A.UC_ARM64_REG_PC, body)
        elif names[i] == "ANativeActivity_finish":
            if mu.reg_read(A.UC_ARM64_REG_X0) != activity:
                fail("finish of something that is not the activity")
            finished.append(True)
        elif names[i] == "pthread_getspecific":
            mu.reg_write(A.UC_ARM64_REG_X0, keys.get(threads[-1], 0))
        elif names[i] == "pthread_setspecific":
            keys[threads[-1]] = mu.reg_read(A.UC_ARM64_REG_X1)
            mu.reg_write(A.UC_ARM64_REG_X0, 0)
        elif names[i] == "ALooper_pollOnce":
            polled.append(True)
        elif names[i].startswith("pthread_"):
            mu.reg_write(A.UC_ARM64_REG_X0, 0)
        elif names[i] == "__android_log_write":
            priority = mu.reg_read(A.UC_ARM64_REG_X0)
            tag, text = (bytes(mu.mem_read(mu.reg_read(r), 5000)).split(b"\0")[0]
                         for r in (A.UC_ARM64_REG_X1, A.UC_ARM64_REG_X2))
            logged.append((priority, tag.decode(), text.decode()))
            mu.reg_write(A.UC_ARM64_REG_X0, 1)

    def trap(_mu, _number, _user):
        x = [mu.reg_read(getattr(A, "UC_ARM64_REG_X%d" % i)) for i in range(9)]
        number = x[8]
        result = 0
        if number == 64:
            if x[0] in (1, 2):
                out.append((x[0], bytes(mu.mem_read(x[1], x[2]))))
            result = x[2]
        elif number == 222:
            size = (x[1] + 0xFFFF) // 0x10000 * 0x10000
            mu.mem_map(top[0], size)
            result, top[0] = top[0], top[0] + size + 0x10000
        elif number in (93, 94):
            status[0] = x[0]
            mu.emu_stop()
        elif number == 49:
            directory.append(bytes(mu.mem_read(x[0], 100)).split(b"\0")[0])
        elif number == 101:
            slept.append(True)
        elif number == 178:
            result = threads[-1]
        elif number == 172:
            result = 100
        elif number not in (215, 226, 98):
            fail("system call %d" % number)
        mu.reg_write(A.UC_ARM64_REG_X0, result)

    mu.hook_add(UC_HOOK_INTR, trap)
    from unicorn import UC_HOOK_CODE
    mu.hook_add(UC_HOOK_CODE, code, begin=host, end=host + 0xFFF)
    # the callee-saved registers hold marks the export must give back
    saved = [getattr(A, "UC_ARM64_REG_X%d" % i) for i in range(19, 30)] + \
            [getattr(A, "UC_ARM64_REG_D%d" % i) for i in range(8, 16)]
    for i, register in enumerate(saved):
        mu.reg_write(register, 0x1111 * (i + 1))
    mu.reg_write(A.UC_ARM64_REG_X0, activity)
    mu.reg_write(A.UC_ARM64_REG_CPACR_EL1, 0x300000)
    mu.reg_write(A.UC_ARM64_REG_SP, stack + 0x7FF000)
    mu.reg_write(A.UC_ARM64_REG_LR, back)
    try:
        mu.emu_start(base + entry, back, count=50_000_000)
    except UcError as error:
        fail("emulation: %s at %#x" % (error, mu.reg_read(A.UC_ARM64_REG_PC) - base))
    if status[0] is None:
        if mu.reg_read(A.UC_ARM64_REG_PC) != back:
            fail("the export did not return")
        for i, register in enumerate(saved):
            if mu.reg_read(register) != 0x1111 * (i + 1):
                fail("a callee-saved register was not restored")
        if mu.reg_read(A.UC_ARM64_REG_SP) != stack + 0x7FF000:
            fail("the stack pointer was not restored")
    # what the system would do next: call what the program left in the activity's table of callbacks
    for slot in range(8):
        callback = struct.unpack("<Q", mu.mem_read(activity + 0x200 + 8 * slot, 8))[0]
        if not callback or status[0] is not None:
            continue
        mu.reg_write(A.UC_ARM64_REG_X0, activity)
        mu.reg_write(A.UC_ARM64_REG_LR, back)
        try:
            mu.emu_start(callback, back, count=50_000_000)
        except UcError as error:
            fail("emulation of a callback: %s at %#x" % (error, mu.reg_read(A.UC_ARM64_REG_PC) - base))
        if status[0] is None:
            for i, register in enumerate(saved):
                if mu.reg_read(register) != 0x1111 * (i + 1):
                    fail("a callback did not restore a register")
        elif not polled:
            fail("a panic on the system's thread ends without letting the finish happen")
    if directory != [b"/data/user/0/app/files"]:
        fail("working directory %s" % directory)
    if status[0] is None and (finished or slept):
        fail("the activity closed although the program returned")
    if status[0] is not None and not (finished and slept):
        fail("the process ends without closing the activity")
    return out, logged, status[0]


def entries(path):
    """What the log holds for what a program writes: a line each, cut every 4000 bytes."""
    text = open(path, "rb").read()
    lines = text.split(b"\n")
    if lines[-1] == b"":
        lines.pop()
    return [line[i:i + 4000] for line in lines for i in range(0, max(len(line), 1), 4000)]


def main():
    data, loads, entry, imports, needed = read(sys.argv[1])
    if len(sys.argv) < 5:
        # what the loader has to bind, for the caller to check
        print("needed: " + " ".join(needed))
        print("imports: " + " ".join(imports.values()))
        return
    own = list(imports.values())
    if own[:len(KEYS)] == KEYS:
        own = own[len(KEYS):]
    if own != RUNTIME or needed != ["liblog.so", "libc.so", "libandroid.so"]:
        fail("imports %s from %s" % (list(imports.values()), needed))
    try:
        import unicorn  # noqa: F401
    except ImportError:
        print("android_lib: not run (no unicorn)")
        return
    out, logged, status = run(data, loads, entry, imports)
    if out:
        fail("written past the log: %r" % out[:3])
    if any(tag != "yerux" for _, tag, _ in logged):
        fail("tag")
    for priority, path in ((4, sys.argv[2]), (6, sys.argv[3])):
        got = [text.encode() for level, _, text in logged if level == priority]
        want = entries(path)
        if got != want:
            fail("priority %d: %r, expected %r" % (priority, got[-4:], want[-4:]))
    if (status or 0) != int(sys.argv[4]):
        fail("exit status %s, expected %s" % (status, sys.argv[4]))


if __name__ == "__main__":
    main()
