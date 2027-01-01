# Debugging a Yerux program

Every transcript below was produced on Linux x86-64 with GNU gdb, readelf and objdump.

## What each target carries

| | Linux x86-64 | Linux AArch64 | Windows x86-64 |
| --- | --- | --- | --- |
| Function names | yes | yes (**new**) | yes, `--debug` (**new**) |
| `.yx` lines | yes | yes (**new**) | no |
| Backtraces | DWARF unwind table | DWARF unwind table (**new**) | what the debugger can guess |
| Parameters, locals, types | yes | no | no |
| Flags | `--debug`, `--dwarf` | `--debug`, `--dwarf` | `--debug` |

- `--debug` turns the optimizer off and adds the debug information. `--dwarf` adds it to an optimized build.
- Without those flags the executable has no symbols. A Linux AArch64 one still has a section table (`.text`,
  `.rodata`, `.bss`) after its loaded bytes, which Android needs ([DESIGN-ANDROID](DESIGN-ANDROID.md)); one with
  `extern` functions, and a Linux x86-64 one, have none.
- A program that declares `extern` functions (dynamically linked) gets **no** debug information on any target.
- `--direct` is ignored with these flags: debug builds always go through the default backend.
- Runtime helpers (allocator, printing, the panic report) have no names and no unwind table.

## gdb on Linux x86-64

`shop.yx`:

```yerux
struct Item { price: Int, count: Int }

fn cost(item: Item) -> Int {
  let total = item.price * item.count
  return total
}

fn main() {
  var sum = 0
  for n in 1..4 {
    let item = Item { price: 10, count: n }
    sum = sum + cost(item)
  }
  print("{sum}")
}
```

Break on a line, look at the stack and the values, step and return to the caller:

```
$ yerux build shop.yx --debug -o shop
$ gdb -q -batch -ex 'break shop.yx:4' -ex run -ex bt -ex 'info args' -ex 'print item.count' \
      -ex next -ex 'print total' -ex finish shop
Breakpoint 1 at 0x400bf2: file shop.yx, line 4.

Breakpoint 1, cost (item=...) at shop.yx:4
4	  let total = item.price * item.count
#0  cost (item=...) at shop.yx:4
#1  0x0000000000400cd3 in main () at shop.yx:12
item = {price = 10, count = 1}
$1 = 1
5	  return total
$2 = 10
0x0000000000400cd3 in main () at shop.yx:12
12	    sum = sum + cost(item)
```

`info locals` lists what is in scope at the current line, and `list` shows the source:

```
$ gdb -q -batch -ex 'break shop.yx:12' -ex run -ex 'info locals' -ex continue -ex 'print sum' -ex 'list 8,13' shop
Breakpoint 1, main () at shop.yx:12
12	    sum = sum + cost(item)
item = {price = 10, count = 1}
n = 1
sum = 0

Breakpoint 1, main () at shop.yx:12
12	    sum = sum + cost(item)
$1 = 10
8	fn main() {
9	  var sum = 0
10	  for n in 1..4 {
11	    let item = Item { price: 10, count: n }
12	    sum = sum + cost(item)
13	  }
```

gdb reads expressions with its own syntax (the units are marked as C for that): `print item.price` reads a field,
and an enum prints its variant and payload. A list prints as its header (`data`, `len`, `cap`).

### After a panic

The panic message already names the line. With this `crash.yx`:

```yerux
fn pick(xs: view List<Int>, i: Int) -> Int {
  return xs.at(i)
}

fn main() {
  var xs = List<Int>.new()
  xs.push(7)
  print("{pick(xs, 3)}")
}
```

the program fails with:

```
panic: index out of range: index 3, length 1
  at crash.yx:2:10
```

The report runs in the runtime, which has no unwind table, so stopping at the exit gives a broken stack. Stop on the
line the message names instead:

```
$ gdb -q -batch -ex 'break crash.yx:2' -ex run -ex bt -ex 'print i' -ex 'print xs' crash
Breakpoint 1, pick (xs=..., i=3) at crash.yx:2
2	  return xs.at(i)
#0  pick (xs=..., i=3) at crash.yx:2
#1  0x0000000000400d49 in main () at crash.yx:8
$1 = 3
$2 = {data = 0x7ffff7ee9008, len = 1, cap = 7}
```

## Linux AArch64

Names, lines and unwinding; no variables. Inspect a binary with any binutils:

```
$ yerux build shop.yx --target aarch64 --debug -o shop64
$ readelf --debug-dump=decodedline shop64 | grep -E "shop.yx +4 " | head -1
shop.yx                                    4            0x4000f8               x
$ readelf -sW shop64 | grep -E " (main|cost)$"
     1: 00000000004000d8   148 FUNC    GLOBAL DEFAULT    1 cost
     2: 000000000040016c   464 FUNC    GLOBAL DEFAULT    1 main
```

A debugger needs AArch64 support: on an AArch64 machine the usual gdb, elsewhere `gdb-multiarch` or `lldb` attached
to `qemu-aarch64 -g 1234 ./shop64` with `target remote :1234` (gdb) or `gdb-remote 1234` (lldb). **Neither was tried
here** (the installed gdb is x86 only). What was checked is the data itself: `tests/a64_unwind.py` runs the program
under qemu one instruction at a time and compares, at each one, the return address the unwind table gives with the
one the call left.

A panic check jumps to code outside every function, so a debugger stopped there shows no name or line.

## Windows

`--debug --target windows` appends a COFF symbol table: function names only. There is no DWARF or PDB, so no lines
or variables, and `--dwarf` is refused. The names were checked from Linux; nothing was run or debugged on Windows.

```
$ yerux build shop.yx --target windows --debug -o shop.exe
$ gdb -q -batch -ex 'info functions cost' shop.exe
All functions matching regular expression "cost":

Non-debugging symbols:
0x00000001400043e0  cost
```

## lldb

lldb was not available where this was written, so these equivalents are **untested**:

| gdb | lldb |
| --- | --- |
| `break shop.yx:4` | `breakpoint set -f shop.yx -l 4` |
| `break cost` | `breakpoint set -n cost` |
| `run`, `bt`, `finish` | `run`, `bt`, `finish` |
| `next`, `step`, `continue` | `next`, `step`, `continue` |
| `info args`, `info locals` | `frame variable` |
| `print item.count` | `p item.count` |

## How it is checked

`tests/gdb_native.sh` drives gdb on x86-64; `tests/debug_symbols.sh` checks the AArch64 and Windows data with
readelf and objdump, and runs the AArch64 checks under qemu when `qemu-aarch64` is on `PATH` or in `QEMU_A64`. How the
x86-64 tables are built: [PANIC_DIAGNOSTICS.md](PANIC_DIAGNOSTICS.md). Editor debugging (DAP) is not covered.
