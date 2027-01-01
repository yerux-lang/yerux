#!/usr/bin/env python3
"""Run a `--target macos-arm64` executable on Linux, under qemu-aarch64, with stand-ins for `libSystem`.

Usage: macho_run.py FILE OUT.elf [QEMU] [ARGS...]     (without QEMU: only write OUT.elf)

The Mach-O segments are copied into a static ELF at the same addresses; each import slot points to a small routine that
makes the Linux system call, taking arguments and giving results as this file understands macOS to do it (flag values,
errno, `struct stat`, variadic arguments on the stack), and then overwrites every register a macOS function may change.
So it tests what the compiler emits against those assumptions. It is not macOS: only the CI job on a macOS runner is.
"""
import os
import struct
import sys

from macho_check import parse

STUBS = 0x200000000
SCRATCH = 0x200100000


class Asm:
    """The few AArch64 instructions the stand-ins need, with labels."""

    def __init__(self):
        self.words, self.labels, self.fixups = [], {}, []

    def emit(self, word):
        self.words.append(word & 0xFFFFFFFF)

    def label(self, name):
        self.labels[name] = len(self.words)

    def to(self, name, kind, extra=0):
        self.fixups.append((len(self.words), name, kind, extra))
        self.emit(0)

    def constant(self, reg, value):
        for half in range(4):
            part = (value >> (16 * half)) & 0xFFFF
            if half == 0:
                self.emit(0xD2800000 | part << 5 | reg)
            elif part:
                self.emit(0xF2800000 | half << 21 | part << 5 | reg)

    def mov(self, d, m):
        self.emit(0xAA0003E0 | m << 16 | d)

    def ldr(self, t, n, offset=0, size=8):
        base = {8: 0xF9400000, 4: 0xB9400000, 2: 0x79400000, 1: 0x39400000}[size]
        self.emit(base | (offset // size) << 10 | n << 5 | t)

    def str(self, t, n, offset=0, size=8):
        base = {8: 0xF9000000, 4: 0xB9000000, 2: 0x79000000, 1: 0x39000000}[size]
        self.emit(base | (offset // size) << 10 | n << 5 | t)

    def add(self, d, n, value):
        self.emit(0x91000000 | value << 10 | n << 5 | d)

    def sub(self, d, n, value):
        self.emit(0xD1000000 | value << 10 | n << 5 | d)

    def add_reg(self, d, n, m):
        self.emit(0x8B000000 | m << 16 | n << 5 | d)

    def cmp(self, n, value):
        self.emit(0xF100001F | value << 10 | n << 5)

    def svc(self, number):
        self.constant(8, number)
        self.emit(0xD4000001)

    def jump_bit_clear(self, reg, bit, name):
        self.to(name, "tbz", (reg, bit))

    def set_bit(self, reg, bit):
        self.emit(0xB2400000 | (64 - bit) % 64 << 16 | reg << 5 | reg)

    def finish(self):
        for at, name, kind, extra in self.fixups:
            distance = self.labels[name] - at
            if kind == "b":
                word = 0x14000000 | distance & 0x3FFFFFF
            elif kind == "bl":
                word = 0x94000000 | distance & 0x3FFFFFF
            elif kind == "cond":
                word = 0x54000000 | (distance & 0x7FFFF) << 5 | extra
            elif kind == "cbz":
                word = 0xB4000000 | (distance & 0x7FFFF) << 5 | extra
            elif kind == "cbnz":
                word = 0xB5000000 | (distance & 0x7FFFF) << 5 | extra
            elif kind == "adr":
                offset = distance * 4 & 0x1FFFFF
                word = 0x10000000 | (offset & 3) << 29 | (offset >> 2) << 5 | extra
            elif kind == "tbz":
                reg, bit = extra
                word = 0x36000000 | (bit >> 5) << 31 | (bit & 31) << 19 | (distance & 0x3FFF) << 5 | reg
            self.words[at] = word
        return b"".join(struct.pack("<I", w) for w in self.words)


EQ, NE, HS, LO, GT = 0, 1, 2, 3, 12
LINUX_TO_MAC_ERRNO = {11: 35, 36: 63, 39: 66, 40: 62, 88: 38, 90: 40, 92: 42, 97: 47, 98: 48, 99: 49, 100: 50,
                      101: 51, 103: 53, 104: 54, 105: 55, 106: 56, 107: 57, 110: 60, 111: 61, 113: 65, 114: 37, 115: 36}
# macOS socket options of SOL_SOCKET and their Linux numbers
OPTIONS = {4: 2, 0x1001: 7, 0x1002: 8, 8: 9, 0x1006: 20, 0x1005: 21, 0x1007: 4}


def leave(a):
    """Return x0, with x1..x18 overwritten."""
    for reg in range(1, 19):
        a.constant(reg, 0xDEAD)
    a.emit(0xD65F03C0)


def checked(a, name):
    """After a system call: on failure set errno (macOS numbers) and return -1."""
    a.constant(9, 0xFFFFFFFFFFFFF001)
    a.emit(0xEB09001F)  # cmp x0, x9
    a.to(name + ".ok", "cond", LO)
    a.emit(0xCB0003E0)  # neg x0, x0
    for linux, mac in LINUX_TO_MAC_ERRNO.items():
        a.cmp(0, linux)
        a.to("%s.not%d" % (name, linux), "cond", NE)
        a.constant(0, mac)
        a.to(name + ".store", "b")
        a.label("%s.not%d" % (name, linux))
    a.label(name + ".store")
    a.constant(9, SCRATCH)
    a.str(0, 9, 0, 4)
    a.emit(0x92800000)  # movn x0, #0
    a.label(name + ".ok")
    leave(a)


def directory(a, name, reg):
    a.emit(0xB1000800 | reg << 5 | 31)  # cmn reg, #2
    a.to(name + ".fd%d" % reg, "cond", NE)
    a.emit(0x92800000 | 99 << 5 | reg)  # movn reg, #99: -100
    a.label(name + ".fd%d" % reg)


def translate_bits(a, source, target, pairs, name):
    for mac, linux in pairs:
        a.jump_bit_clear(source, mac, "%s.bit%d" % (name, mac))
        a.set_bit(target, linux)
        a.label("%s.bit%d" % (name, mac))


def futex(a, address, operation, value):
    """futex(address register, operation, value register); x0..x5 and x8 are used."""
    a.mov(0, address)
    a.constant(1, operation)
    a.mov(2, value)
    a.constant(3, 0)
    a.svc(98)


def lock_word(a, name, reg):
    """Take the lock whose word `reg` points to (0 free, 1 taken); x6..x8 and x0..x3 are used."""
    a.label(name + ".take")
    a.emit(0x885FFC00 | reg << 5 | 6)  # ldaxr w6, [reg]
    a.to(name + ".free", "cbz", 6)
    a.constant(7, 1)
    futex(a, reg, 0, 7)
    a.to(name + ".take", "b")
    a.label(name + ".free")
    a.constant(7, 1)
    a.emit(0x8806FC00 | reg << 5 | 7)  # stlxr w6, w7, [reg]
    a.to(name + ".taken", "cbz", 6)
    a.to(name + ".take", "b")
    a.label(name + ".taken")


def threads(a, name):
    """pthread stand-ins: a thread is a `clone` whose id word the kernel clears when it ends; a mutex is a futex word
    and a condition variable a counter of broadcasts. x9..x15 keep values over the system calls."""
    if name in ("_pthread_attr_init", "_pthread_attr_destroy", "_pthread_mutex_init", "_pthread_cond_init"):
        a.str(31, 0, 0)
        a.constant(0, 0)
    elif name == "_pthread_attr_setstacksize":
        a.str(1, 0, 0)
        a.constant(0, 0)
    elif name == "_pthread_mutex_lock":
        a.mov(9, 0)
        lock_word(a, name, 9)
        a.constant(0, 0)
    elif name == "_pthread_mutex_unlock":
        a.mov(9, 0)
        a.emit(0x889FFC1F | 9 << 5)  # stlr wzr, [x9]
        a.constant(10, 1)
        futex(a, 9, 1, 10)
        a.constant(0, 0)
    elif name == "_pthread_cond_wait":
        a.mov(9, 0)
        a.mov(10, 1)
        a.ldr(11, 9, 0, 4)
        a.emit(0x889FFC1F | 10 << 5)
        a.constant(12, 1)
        futex(a, 10, 1, 12)
        futex(a, 9, 0, 11)
        lock_word(a, name, 10)
        a.constant(0, 0)
    elif name == "_pthread_cond_broadcast":
        a.mov(9, 0)
        a.label(name + ".count")
        a.emit(0x885FFC00 | 9 << 5 | 6)  # ldaxr w6, [x9]
        a.add(6, 6, 1)
        a.emit(0x8807FC00 | 9 << 5 | 6)  # stlxr w7, w6, [x9]
        a.emit(0x35000000 | (-3 & 0x7FFFF) << 5 | 7)  # cbnz w7: try again
        a.constant(10, 0x7FFFFFFF)
        futex(a, 9, 1, 10)
        a.constant(0, 0)
    elif name == "_pthread_create":
        a.mov(9, 0)  # handle
        a.mov(12, 2)  # start
        a.mov(13, 3)  # argument
        a.constant(14, 0x800000)  # no attributes: the system's default stack
        a.to(name + ".sized", "cbz", 1)
        a.ldr(14, 1)  # stack size
        a.label(name + ".sized")
        a.constant(0, 0)
        a.mov(1, 14)
        a.constant(2, 3)
        a.constant(3, 0x22)
        a.emit(0x92800004)
        a.constant(5, 0)
        a.svc(222)
        a.mov(15, 0)  # the mapping: its first word is the thread id, the top its stack
        a.str(15, 9)
        a.constant(0, 0x350F00)
        a.add_reg(1, 15, 14)
        a.mov(2, 15)
        a.constant(3, 0)
        a.mov(4, 15)
        a.svc(220)
        a.to(name + ".child", "cbz", 0)
        a.constant(0, 0)
        leave(a)
        a.label(name + ".child")
        a.add(9, 15, 8)  # its own cell for the one key the stand-ins have
        a.emit(0xD51BD040 | 9)  # msr tpidr_el0, x9
        a.mov(0, 13)
        a.emit(0xD63F0000 | 12 << 5)  # blr x12
        a.constant(0, 0)
        a.svc(93)
    elif name == "_pthread_join":
        a.mov(9, 0)
        a.label(name + ".wait")
        a.ldr(10, 9, 0, 4)
        a.to(name + ".joined", "cbz", 10)
        futex(a, 9, 0, 10)
        a.to(name + ".wait", "b")
        a.label(name + ".joined")
        a.constant(0, 0)
    leave(a)


def keys(a, name):
    """The one thread key of a program with callbacks: a cell for each thread, which tpidr_el0 points at (the main
    thread has none set and uses one of the scratch area). The destructor is not run."""
    if name == "_pthread_key_create":
        a.str(31, 0, 0)
        a.constant(0, 0)
    else:
        a.emit(0xD53BD040 | 9)  # mrs x9, tpidr_el0
        a.to(name + ".set", "cbnz", 9)
        a.constant(9, SCRATCH + 8)
        a.label(name + ".set")
        if name == "_pthread_getspecific":
            a.ldr(0, 9)
        else:
            a.str(1, 9)
            a.constant(0, 0)
    leave(a)


def sockets(a, name):
    """The socket calls: Linux calls with the arguments as macOS gives them. Values are kept in x9..x15."""
    if name in ("_socket", "_accept", "_listen"):
        if name == "_socket":
            a.cmp(0, 30)
            a.emit(0x54000000 | 2 << 5 | NE)
            a.constant(0, 10)
        a.svc({"_socket": 198, "_accept": 202, "_listen": 201}[name])
        checked(a, name)
    elif name in ("_connect", "_bind"):
        a.sub(31, 31, 32)
        for k in range(4):
            a.ldr(9, 1, k * 8)
            a.str(9, 31, k * 8)
        a.ldr(9, 31, 1, 1)  # the family
        a.cmp(9, 30)
        a.emit(0x54000000 | 2 << 5 | NE)
        a.constant(9, 10)
        a.str(9, 31, 0, 2)
        a.add(1, 31, 0)
        a.svc(203 if name == "_connect" else 200)
        a.add(31, 31, 32)
        checked(a, name)
    elif name == "_sendto":
        a.cmp(3, 0)
        a.to(name + ".plain", "cond", EQ)
        a.emit(0xD4200000)  # no flag is expected
        a.label(name + ".plain")
        a.constant(3, 0x4000)  # no signal for a closed connection, as SO_NOSIGPIPE asks
        a.cmp(4, 0)
        a.to(name + ".connected", "cond", EQ)
        a.sub(31, 31, 32)
        for k in range(4):
            a.ldr(9, 4, k * 8)
            a.str(9, 31, k * 8)
        a.ldr(9, 31, 1, 1)  # the family
        a.cmp(9, 30)
        a.emit(0x54000000 | 2 << 5 | NE)
        a.constant(9, 10)
        a.str(9, 31, 0, 2)
        a.add(4, 31, 0)
        a.svc(206)
        a.add(31, 31, 32)
        a.to(name + ".sent", "b")
        a.label(name + ".connected")
        a.svc(206)
        a.label(name + ".sent")
        checked(a, name)
    elif name == "_recvfrom":
        a.mov(9, 4)
        a.svc(207)
        a.cmp(9, 0)
        a.to(name + ".done", "cond", EQ)
        a.ldr(10, 9, 0, 1)
        a.cmp(10, 10)
        a.emit(0x54000000 | 2 << 5 | NE)
        a.constant(10, 30)
        a.str(10, 9, 1, 1)
        a.constant(10, 16)
        a.str(10, 9, 0, 1)
        a.label(name + ".done")
        checked(a, name)
    elif name in ("_getsockname", "_getpeername"):
        a.mov(9, 1)
        a.svc(204 if name == "_getsockname" else 205)
        a.cmp(0, 0)
        a.to(name + ".failed", "cond", NE)
        a.ldr(10, 9, 0, 1)
        a.cmp(10, 10)
        a.emit(0x54000000 | 2 << 5 | NE)
        a.constant(10, 30)
        a.str(10, 9, 1, 1)
        a.constant(10, 16)
        a.str(10, 9, 0, 1)
        a.label(name + ".failed")
        checked(a, name)
    elif name in ("_setsockopt", "_getsockopt"):
        a.cmp(1, 0xFFF)  # 0xffff does not fit the immediate: every other level is small
        a.to(name + ".level", "cond", 9)  # LS
        a.constant(1, 1)
        for mac, linux in OPTIONS.items():
            a.constant(10, mac)
            a.emit(0xEB0A005F)  # cmp x2, x10
            a.to("%s.not%d" % (name, mac), "cond", NE)
            a.constant(2, linux)
            a.to(name + ".level", "b")
            a.label("%s.not%d" % (name, mac))
        if name == "_setsockopt":
            a.constant(0, 0)  # SO_NOSIGPIPE: see _sendto
            leave(a)
        a.label(name + ".level")
        a.svc(208 if name == "_setsockopt" else 209)
        checked(a, name)
    elif name == "_poll":
        a.sub(31, 31, 16)
        a.mov(9, 2)
        a.constant(2, 0)
        a.cmp(9, 0)
        a.jump_bit_clear(9, 63, name + ".limit")
        a.to(name + ".call", "b")
        a.label(name + ".limit")
        a.constant(10, 1000)
        a.emit(0x9ACA0800 | 9 << 5 | 11)  # udiv x11, x9, x10
        a.emit(0x9B0AA56C)  # msub x12, x11, x10, x9
        a.str(11, 31, 0)
        a.constant(10, 1000000)
        a.emit(0x9B0A7D8C)  # mul x12, x12, x10
        a.str(12, 31, 8)
        a.add(2, 31, 0)
        a.label(name + ".call")
        a.constant(3, 0)
        a.constant(4, 0)
        a.svc(73)
        a.add(31, 31, 16)
        checked(a, name)
    elif name == "_flock":
        a.svc(32)
        checked(a, name)
    elif name == "_fcntl":
        a.cmp(1, 51)  # F_FULLFSYNC: fsync is what Linux has
        a.to(name + ".status", "cond", NE)
        a.svc(82)
        checked(a, name + ".sync")
        a.label(name + ".status")
        a.mov(10, 1)
        a.ldr(9, 31)  # the variadic argument
        a.cmp(10, 4)  # F_SETFL
        a.to(name + ".command", "cond", NE)
        a.constant(2, 2)  # O_RDWR
        a.jump_bit_clear(9, 2, name + ".apply")
        a.set_bit(2, 11)
        a.to(name + ".apply", "b")
        a.label(name + ".command")
        a.mov(2, 9)
        a.cmp(10, 67)  # F_DUPFD_CLOEXEC
        a.to(name + ".apply", "cond", NE)
        a.constant(1, 1030)
        a.label(name + ".apply")
        a.cmp(10, 3)  # F_GETFL
        a.to(name + ".call", "cond", NE)
        a.svc(25)
        a.constant(9, 0)
        a.jump_bit_clear(0, 11, name + ".blocking")
        a.constant(9, 4)
        a.label(name + ".blocking")
        a.mov(0, 9)
        leave(a)
        a.label(name + ".call")
        a.svc(25)
        checked(a, name)


def processes(a, name):
    if name == "_fork":
        a.constant(0, 17)  # SIGCHLD
        for reg in range(1, 5):
            a.constant(reg, 0)
        a.svc(220)
    elif name in ("_execve", "_wait4", "_kill"):
        a.svc({"_execve": 221, "_wait4": 260, "_kill": 129}[name])
    elif name == "_dup2":
        a.emit(0xEB01001F)  # cmp x0, x1
        a.to(name + ".same", "cond", EQ)
        a.constant(2, 0)
        a.svc(24)
        a.label(name + ".same")
        a.mov(0, 1)
    elif name == "_pipe":
        a.constant(1, 0)
        a.svc(59)
    elif name == "_signal":
        a.sub(31, 31, 32)
        a.str(1, 31, 0)
        a.str(31, 31, 8)
        a.str(31, 31, 16)
        a.str(31, 31, 24)
        a.add(1, 31, 0)
        a.constant(2, 0)
        a.constant(3, 8)
        a.svc(134)
        a.add(31, 31, 32)
    checked(a, name)


def guards(a, name):
    """sigaltstack and sigaction as macOS has them; the handler gets a macOS siginfo and ucontext made from the Linux
    ones. SCRATCH + 8 holds the handler."""
    if name == "_sigaltstack":
        a.sub(31, 31, 32)
        a.ldr(9, 0, 0)
        a.str(9, 31, 0)
        a.str(31, 31, 8)
        a.ldr(9, 0, 8)
        a.str(9, 31, 16)
        a.add(0, 31, 0)
        a.constant(1, 0)
        a.svc(132)
        a.add(31, 31, 32)
        checked(a, name)
        return
    if name == "_sigaction":
        a.cmp(0, 10)  # SIGBUS is 7 on Linux
        a.emit(0x54000000 | 2 << 5 | NE)
        a.constant(0, 7)
        a.ldr(9, 1, 0)
        a.sub(31, 31, 32)
        for at in range(0, 32, 8):
            a.str(31, 31, at)
        a.to(name + ".default", "cbz", 9)
        a.constant(10, SCRATCH + 8)
        a.str(9, 10)
        a.to(name + ".wrapper", "adr", 9)
        a.str(9, 31, 0)
        a.constant(9, 0x08000004)  # SA_ONSTACK | SA_SIGINFO
        a.str(9, 31, 8)
        a.label(name + ".default")
        a.add(1, 31, 0)
        a.constant(2, 0)
        a.constant(3, 8)
        a.svc(134)
        a.add(31, 31, 32)
        checked(a, name)
        a.label(name + ".wrapper")
        a.emit(0xA9BF7BFD)  # stp x29, x30, [sp, #-16]!
        a.sub(31, 31, 368)  # info at 0, context at 32, machine context at 96
        a.ldr(9, 1, 16)
        a.str(9, 31, 24)
        a.add(9, 31, 96)
        a.str(9, 31, 32 + 48)
        a.ldr(9, 2, 432)
        a.str(9, 31, 96 + 264)
        a.cmp(0, 7)
        a.emit(0x54000000 | 2 << 5 | NE)
        a.constant(0, 10)
        a.add(1, 31, 0)
        a.add(2, 31, 32)
        a.constant(9, SCRATCH + 8)
        a.ldr(9, 9)
        a.emit(0xD63F0000 | 9 << 5)  # blr x9
        a.add(31, 31, 368)
        a.emit(0xA8C17BFD)  # ldp x29, x30, [sp], #16
        a.emit(0xD65F03C0)
        return


def stand_ins(imports):
    a = Asm()
    plain = {"_write": 64, "_read": 63, "_close": 57, "_lseek": 62, "_munmap": 215, "_mprotect": 226,
             "_nanosleep": 101, "_fsync": 82, "_ftruncate": 46, "_chdir": 49, "_getpid": 172,
             "_setsid": 157, "_umask": 166}
    # a program may declare a symbol the runtime imports too: one stand-in serves both slots
    for name in dict.fromkeys(imports):
        a.label(name)
        if name in ("_pthread_key_create", "_pthread_getspecific", "_pthread_setspecific"):
            keys(a, name)
        elif name.startswith("_pthread_"):
            threads(a, name)
        elif name in ("_sigaltstack", "_sigaction"):
            guards(a, name)
        elif name == "__NSGetExecutablePath":
            # the emulator runs FILE.elf, a copy of FILE: answer FILE
            a.mov(9, 0)
            a.sub(31, 31, 32)
            a.constant(0, int.from_bytes(b"/proc/se", "little"))
            a.str(0, 31, 0)
            a.constant(0, int.from_bytes(b"lf/exe\0\0", "little"))
            a.str(0, 31, 8)
            a.constant(0, 0)
            a.sub(0, 0, 100)
            a.add(1, 31, 0)
            a.mov(2, 9)
            a.constant(3, 1000)
            a.svc(78)
            a.sub(0, 0, 4)
            a.add_reg(10, 9, 0)
            a.str(31, 10, 0, 1)
            a.add(31, 31, 32)
            a.constant(0, 0)
            leave(a)
        elif name == "_realpath":
            a.mov(9, 0)
            a.mov(10, 1)
            a.label(name + ".byte")
            a.ldr(11, 9, 0, 1)
            a.str(11, 10, 0, 1)
            a.add(9, 9, 1)
            a.add(10, 10, 1)
            a.to(name + ".end", "cbz", 11)
            a.to(name + ".byte", "b")
            a.label(name + ".end")
            a.mov(0, 1)
            leave(a)
        elif name == "_flock":
            sockets(a, name)
        elif name in ("_socket", "_connect", "_accept", "_sendto", "_recvfrom", "_bind", "_listen", "_getsockname",
                      "_getpeername", "_setsockopt", "_getsockopt", "_poll", "_fcntl"):
            sockets(a, name)
        elif name in ("_fork", "_execve", "_wait4", "_kill", "_dup2", "_pipe", "_signal"):
            processes(a, name)
        elif name in plain:
            a.svc(plain[name])
            checked(a, name)
        elif name == "_exit":
            a.svc(94)
        elif name == "___error":
            a.constant(0, SCRATCH)
            leave(a)
        elif name == "_openat":
            directory(a, name, 0)
            a.ldr(3, 31)  # the mode is a variadic argument: on the stack
            a.constant(10, 3)
            a.emit(0x8A0A0049)  # and x9, x2, x10
            translate_bits(a, 2, 9, [(9, 6), (11, 7), (10, 9), (3, 10), (2, 11), (20, 14), (8, 15), (24, 19)], name)
            a.mov(2, 9)
            a.svc(56)
            checked(a, name)
        elif name == "_mmap":
            a.constant(10, 0x13)
            a.emit(0x8A0A0069)  # and x9, x3, x10
            translate_bits(a, 3, 9, [(12, 5)], name)
            a.mov(3, 9)
            a.svc(222)
            checked(a, name)
        elif name == "_clock_gettime":
            a.cmp(0, 6)
            a.emit(0x54000000 | 2 << 5 | NE)
            a.constant(0, 1)
            a.svc(113)
            checked(a, name)
        elif name == "_getcwd":
            a.mov(10, 0)
            a.svc(17)
            a.constant(9, 0xFFFFFFFFFFFFF001)
            a.emit(0xEB09001F)
            a.to(name + ".failed", "cond", HS)
            a.mov(0, 10)
            leave(a)
            a.label(name + ".failed")
            a.emit(0xCB0003E0)
            a.constant(9, SCRATCH)
            a.str(0, 9, 0, 4)
            a.constant(0, 0)
            leave(a)
        elif name == "___getdirentries64":
            # Linux records into a buffer of its own, written back with the macOS layout and lengths
            a.mov(12, 1)
            a.constant(1, SCRATCH + 4096)
            a.constant(2, 16384)
            a.svc(61)
            a.cmp(0, 0)
            a.to(name + ".more", "cond", GT)
            checked(a, name + ".end")
            a.label(name + ".more")
            a.constant(13, SCRATCH + 4096)
            a.add_reg(14, 13, 0)  # end of the Linux records
            a.mov(15, 12)
            a.label(name + ".record")
            a.ldr(9, 13, 0)
            a.str(9, 15, 0)
            a.ldr(9, 13, 18, 1)
            a.str(9, 15, 20, 1)  # type
            a.constant(16, 0)  # name length
            a.label(name + ".byte")
            a.add_reg(17, 13, 16)
            a.ldr(9, 17, 19, 1)
            a.add_reg(17, 15, 16)
            a.str(9, 17, 21, 1)
            a.to(name + ".named", "cbz", 9)
            a.add(16, 16, 1)
            a.to(name + ".byte", "b")
            a.label(name + ".named")
            a.str(16, 15, 18, 2)
            a.add(17, 16, 29)  # 21 + length + null, rounded up to 8
            a.emit(0x927DF000 | 17 << 5 | 17)  # and x17, x17, #~7
            a.str(17, 15, 16, 2)
            a.add_reg(15, 15, 17)
            a.ldr(9, 13, 16, 2)
            a.add_reg(13, 13, 9)
            a.emit(0xEB0E01BF)  # cmp x13, x14
            a.to(name + ".record", "cond", LO)
            a.emit(0xCB0C01E0)  # sub x0, x15, x12
            leave(a)
        elif name == "_strlen":
            a.mov(9, 0)
            a.constant(0, 0)
            a.label(name + ".next")
            a.add_reg(10, 9, 0)
            a.ldr(11, 10, 0, 1)
            a.to(name + ".end", "cbz", 11)
            a.add(0, 0, 1)
            a.to(name + ".next", "b")
            a.label(name + ".end")
            leave(a)
        elif name in ("_mkdirat", "_unlinkat", "_renameat", "_fchmodat", "_faccessat", "_readlinkat", "_symlinkat",
                      "_linkat"):
            directory(a, name, 1 if name == "_symlinkat" else 0)
            if name in ("_renameat", "_linkat"):
                directory(a, name, 2)
            if name == "_unlinkat":
                a.constant(9, 0)
                a.jump_bit_clear(2, 7, name + ".file")
                a.constant(9, 0x200)
                a.label(name + ".file")
                a.mov(2, 9)
            a.svc({"_mkdirat": 34, "_unlinkat": 35, "_renameat": 38, "_fchmodat": 53, "_faccessat": 48, "_readlinkat": 78,
                   "_symlinkat": 36, "_linkat": 37}[name])
            if name == "_unlinkat":
                a.emit(0xB1000000 | 21 << 10 | 31)  # cmn x0, #21: macOS says EPERM for a directory
                a.emit(0x54000000 | 2 << 5 | NE)
                a.emit(0x92800000)  # movn x0, #0: -1
            checked(a, name)
        elif name == "_arc4random_buf":
            a.constant(2, 0)
            a.svc(278)
            leave(a)
        elif name in ("_fstat", "_fstatat"):
            # call Linux into a 128-byte buffer on the stack, then write the macOS layout
            a.sub(31, 31, 144)
            if name == "_fstat":
                a.mov(12, 1)
                a.add(1, 31, 0)
                a.svc(80)
            else:
                directory(a, name, 0)
                a.mov(12, 2)
                a.constant(9, 0)
                a.jump_bit_clear(3, 5, name + ".follow")
                a.constant(9, 0x100)
                a.label(name + ".follow")
                a.mov(3, 9)
                a.add(2, 31, 0)
                a.svc(79)
            a.cmp(0, 0)
            a.to(name + ".copy", "cond", EQ)
            a.add(31, 31, 144)
            checked(a, name + ".error")
            a.label(name + ".copy")
            for at in range(0, 144, 8):
                a.str(31, 12, at)
            for source, width, target, into in [(0, 4, 0, 4), (16, 2, 4, 2), (8, 8, 8, 8), (88, 8, 48, 8),
                                                (96, 8, 56, 8), (48, 8, 96, 8)]:
                a.ldr(9, 31, source, width)
                a.str(9, 12, target, into)
            a.add(31, 31, 144)
            a.constant(0, 0)
            leave(a)
        else:
            sys.exit("macho_run: no stand-in for " + name)
    return a


def build(path, out):
    data = open(path, "rb").read()
    segments, commands = parse(data)
    text, store = segments[1], segments[2]
    got = [s for s in store[7] if s[0] == "__got"][0]
    symoff, nsyms, stroff, _ = struct.unpack_from("<4I", commands[0x2], 8)
    imports = []
    for i in range(nsyms):
        strx, ntype = struct.unpack_from("<IB", data, symoff + 16 * i)
        if ntype != 1:  # a function name of a --debug build
            continue
        imports.append(data[stroff + strx:data.index(b"\0", stroff + strx)].decode())
    entry = text[1] + struct.unpack_from("<Q", commands[0x80000028], 8)[0]

    a = stand_ins(imports)
    # the start of the process: main(argc, argv, envp), then exit_group with what it returns
    a.label("start")
    a.ldr(0, 31)
    a.add(1, 31, 8)
    a.add(9, 0, 1)
    a.emit(0x8B090C22)  # add x2, x1, x9, lsl #3
    a.constant(16, entry)
    a.emit(0xD63F0200)  # blr x16
    a.svc(94)
    stubs = a.finish()
    slots = b"".join(struct.pack("<Q", STUBS + 4 * a.labels[name]) for name in imports)
    slots += b"\0" * (got[2] - len(slots))

    # (address, file bytes, memory size, flags)
    parts = [(text[1], data[text[3]:text[3] + text[4]], text[2], 5),
             (store[1], slots, store[2], 6),
             (STUBS, stubs, len(stubs), 5),
             (SCRATCH, b"", 0x10000, 6)]
    offset, headers, body = 0x10000, b"", b""
    for address, content, memory, flags in parts:
        headers += struct.pack("<2I6Q", 1, flags, offset, address, address, len(content), memory, 0x10000)
        content += b"\0" * (-len(content) % 0x10000)
        body += content
        offset += len(content)
    start = STUBS + 4 * a.labels["start"]
    head = b"\x7fELF\x02\x01\x01" + b"\0" * 9
    head += struct.pack("<2HI3QI6H", 2, 183, 1, start, 64, 0, 0, 64, 56, len(parts), 0, 0, 0)
    head += headers
    with open(out, "wb") as file:
        file.write(head + b"\0" * (0x10000 - len(head)) + body)
    os.chmod(out, 0o755)


def main():
    path, out = sys.argv[1], sys.argv[2]
    build(path, out)
    if len(sys.argv) > 3:
        qemu = sys.argv[3]
        os.execv(qemu, [qemu, "-0", path, out] + sys.argv[4:])


if __name__ == "__main__":
    main()
