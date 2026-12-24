#!/usr/bin/env python3
"""Check the unwind table of an AArch64 executable against its execution.

usage: python3 -I tests/a64_unwind.py QEMU PROGRAM

Runs PROGRAM under `qemu-aarch64 -g`, single-stepping through the debugger protocol. At every instruction inside a
function described by .debug_frame it computes the return address from the table, as a debugger would, and compares it
with the one the call actually left. Only needs readelf and qemu."""
import os, re, socket, subprocess, sys, tempfile, time

qemu, program = sys.argv[1], sys.argv[2]

# readelf's interpreted table: for each function, rows of (pc, CFA register, offset, where the return address is)
text = subprocess.run(["readelf", "--debug-dump=frames-interp", program], capture_output=True, text=True,
                      env={**os.environ, "LC_ALL": "C"}, check=True).stdout
functions = []
for block in text.split("\n\n"):
    head = re.search(r"FDE cie=\S+ pc=([0-9a-f]+)\.\.([0-9a-f]+)", block)
    if not head:
        continue
    start, end = int(head[1], 16), int(head[2], 16)
    rows, columns = [], []
    for line in block.splitlines():
        words = line.split()
        if words[:2] == ["LOC", "CFA"]:
            columns = words
        elif columns and words and re.fullmatch(r"[0-9a-f]{16}", words[0]):
            row = dict(zip(columns, words))
            reg, offset = row["CFA"].split("+")
            assert reg == "sp", row
            rows.append((int(words[0], 16), int(offset), row.get("ra", "u")))
    if not rows:
        rows = [(start, 0, "u")]
    functions.append((start, end, rows))
assert functions, "no unwind table"

directory = tempfile.mkdtemp()
path = os.path.join(directory, "gdb")
child = subprocess.Popen([qemu, "-g", path, program], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
link = socket.socket(socket.AF_UNIX)
for _ in range(500):
    try:
        link.connect(path)
        break
    except OSError:
        time.sleep(0.01)


def command(body):
    link.sendall(b"$%s#%02x" % (body.encode(), sum(body.encode()) % 256))
    reply = b""
    while not re.search(rb"#[0-9a-f]{2}$", reply):
        chunk = link.recv(65536)
        assert chunk, "qemu closed the connection"
        reply += chunk
    link.sendall(b"+")
    return reply[reply.index(b"$") + 1:-3].decode()


def word(hex16):
    return int.from_bytes(bytes.fromhex(hex16), "little")


def registers():
    data = command("g")
    x = [word(data[i * 16:i * 16 + 16]) for i in range(33)]
    return x[30], x[31], x[32]  # link register, sp, pc


shadow, checked, previous, failures = [], 0, None, []
entries = {f[0] for f in functions}
for step in range(2_000_000):
    lr, sp, pc = registers()
    if pc in entries:
        shadow.append(lr)
    elif shadow and pc == shadow[-1]:
        shadow.pop()
    inside = next((f for f in functions if f[0] <= pc < f[1]), None)
    if inside and shadow:
        _, offset, where = [r for r in inside[2] if r[0] <= pc][-1]
        if where.startswith("c"):
            found = word(command("m%x,8" % (sp + offset + int(where[1:] or "0"))))
        else:
            found = lr
        checked += 1
        if found != shadow[-1]:
            failures.append("pc %x: table gives %x, the call left %x" % (pc, found, shadow[-1]))
            break
    if command("s").startswith("W"):
        break
child.kill()
os.unlink(path) if os.path.exists(path) else None
os.rmdir(directory)
if failures or checked < 50:
    print("a64_unwind: FAIL", failures or "only %d instructions checked" % checked)
    sys.exit(1)
print("a64_unwind: return address right at %d instructions" % checked)
