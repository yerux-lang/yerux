"""Differential Linux x64 optimizer tests with an independent result oracle."""
import re
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import random
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
MAX = (1 << 63) - 1
BOUNDS = "index out of range"
CASES = ("safe", "negative", "past", "stale", "after", "other", "reset",
         "offset", "empty", "skip", "max", "overflow", "sub", "mul", "array", "grow",
         "hoist", "trap", "bounds", "unroll", "guard", "guard", "switch", "mag", "lftr", "lftr", "limit")
MODES = ("default", "NO_SROA", "NO_INLINE", "NO_RANGES", "NO_LOOPS", "NO_VERSION", "NO_GUARD_FOLD",
         "NO_ROTATE", "NO_UNSWITCH", "NO_MAGNITUDE", "NO_LFTR", "NO_CONSTS", "NO_LIMIT_STEP", "direct")
LOOP_CASES = ("hoist", "trap", "bounds", "unroll", "guard", "switch", "mag", "lftr", "limit")


def generate_loop(seed, kind):
    """Nested loops over lists and invariant checked arithmetic: hoisting must not move a failure or a header write."""
    rng = random.Random(seed)
    lines = ["fn main() {"]
    output = []
    panic = None
    if kind == "hoist":
        xs = rng.choices(range(-9, 10), k=rng.randrange(1, 6))
        rows, cols, stride = rng.randrange(0, 4), rng.randrange(0, 5), rng.randrange(1, 4)
        grow = rng.choice([True, False])
        lines.append("  var xs = List<Int>.new()")
        lines.extend(f"  xs.push({v})" for v in xs)
        lines += ["  var total = 0", "  var i = 0", f"  while i < {rows} {{", "    var j = 0", f"    while j < {cols} {{"]
        if grow:
            lines.append("      if (i + j) % 3 == 0 { xs.push(j) }")
        lines += [f"      total = total + xs.at((i * {stride} + j) % xs.len())", "      print(total)",
                  "      j = j + 1", "    }", "    i = i + 1", "  }", "  print(total)"]
        total = 0
        for i in range(rows):
            for j in range(cols):
                if grow and (i + j) % 3 == 0:
                    xs.append(j)
                total += xs[(i * stride + j) % len(xs)]
                output.append(total)
        output.append(total)
    elif kind == "trap":
        a = rng.choice([3, MAX // 2 + 1, -(MAX // 2) - 2, 1 << 40, 7])
        b = rng.choice([2, 3, 1 << 30, 5])
        count = rng.randrange(0, 3)
        early = rng.choice([True, False])
        lines += ["  var t = 0", "  var j = 0", f"  let a = {a}", f"  let b = {b}", f"  while j < {count} {{"]
        if early:
            lines.append("    print(j)")
        lines += ["    t = t + a * b", "    j = j + 1", "  }", "  print(t)"]
        t = 0
        for j in range(count):
            if early:
                output.append(j)
            if not -MAX - 1 <= a * b <= MAX:
                panic = "integer overflow in multiplication"
                break
            t += a * b
            if not -MAX - 1 <= t <= MAX:
                panic = "integer overflow in addition"
                break
        if not panic:
            output.append(t)
    elif kind == "bounds":
        n = rng.randrange(1, 10)
        rows, cols, stride = rng.randrange(0, 4), rng.randrange(0, 5), rng.randrange(1, 5)
        base = rng.randrange(-1, 3)
        lines += ["  var xs = List<Int>.new()", f"  for k in 0..{n} {{ xs.push(k * 3) }}", "  var s = 0", "  var i = 0",
                  f"  while i < {rows} {{", "    var k = 0", f"    while k < {cols} {{",
                  f"      s = s + xs.at(i * {stride} + k + {base})", "      print(s)", "      k = k + 1", "    }",
                  "    i = i + 1", "  }", "  print(s)"]
        s = 0
        for i in range(rows):
            for k in range(cols):
                idx = i * stride + k + base
                if not 0 <= idx < n:
                    panic = BOUNDS
                    break
                s += idx * 3
                output.append(s)
            if panic:
                break
        if not panic:
            output.append(s)
    elif kind == "guard":
        # a counted loop up to a variable limit (versioned with a guard): the failing iteration must not move
        n = rng.choice([1, 2, 5, 63, 64, 65, 70, 130, 300])
        delta = rng.choice([-2, -1, 0, 0, 0, 1, 2])
        rows, stride, base = rng.randrange(1, 4), rng.randrange(0, 4), rng.randrange(-2, 3)
        start = rng.randrange(0, 3)
        scale = rng.choice([1, 1, 1 << 55])
        every = rng.choice([1, 7, 50])
        xs = [k * 3 - 5 for k in range(n)]
        limit = n + delta
        lines += ["  var xs = List<Int>.new()", f"  for k in 0..{n} {{ xs.push(k * 3 - 5) }}",
                  f"  let m = xs.len() + {delta}", "  var s = 0", "  var i = 0", f"  while i < {rows} {{",
                  f"    var k = {start}", "    while k < m {",
                  f"      s = s + xs.at(i * {stride} + k + {base}) * {scale}",
                  f"      if k % {every} == 0 {{ print(s) }}", "      k = k + 1", "    }", "    i = i + 1", "  }",
                  "  print(s)"]
        s = 0
        for i in range(rows):
            for k in range(start, limit):
                idx = i * stride + k + base
                if not 0 <= idx < n:
                    panic = BOUNDS
                    break
                if not -MAX - 1 <= xs[idx] * scale <= MAX:
                    panic = "integer overflow in multiplication"
                    break
                s += xs[idx] * scale
                if not -MAX - 1 <= s <= MAX:
                    panic = "integer overflow in addition"
                    break
                if k % every == 0:
                    output.append(s)
            if panic:
                break
        if not panic:
            output.append(s)
    elif kind == "lftr":
        # a counter that only feeds sums with an invariant: the test compares the running sum with the end value
        n = rng.choice([1, 2, 5, 17, 64, 90])
        delta = rng.choice([-3, -1, 0, 0, 0, 1, 2])
        rows, stride, base = rng.randrange(1, 4), rng.randrange(0, 4), rng.randrange(-2, 3)
        start = rng.randrange(0, 3)
        every = rng.choice([1, 5, 50])
        second = rng.choice([True, False])
        xs = [k * 3 - 5 for k in range(n)]
        limit = n + delta
        body = f"s = s + xs.at(i * {stride} + b + k)" + (" - xs.at(b + k + 1)" if second else "")
        lines += ["  var xs = List<Int>.new()", f"  for k in 0..{n} {{ xs.push(k * 3 - 5) }}",
                  f"  let m = xs.len() + {delta}", f"  let b = xs.at(0) + {base + 5}", "  var s = 0", "  var i = 0",
                  f"  while i < {rows} {{", f"    var k = {start}", "    while k < m {", f"      {body}",
                  f"      if k % {every} == 0 {{ print(s) }}", "      k = k + 1", "    }", "    i = i + 1", "  }",
                  "  print(s)"]
        s = 0
        for i in range(rows):
            for k in range(start, limit):
                idx = i * stride + base + k
                if not 0 <= idx < n:
                    panic = BOUNDS
                    break
                s += xs[idx]
                if second:
                    if not 0 <= base + k + 1 < n:
                        panic = BOUNDS
                        break
                    s -= xs[base + k + 1]
                if k % every == 0:
                    output.append(s)
            if panic:
                break
        if not panic:
            output.append(s)
    elif kind == "limit":
        # two ends that approach each other: `hi - 1` after `lo < hi` is unchecked, a second one is not
        low = -MAX - 1
        lo0 = rng.choice([low, low + 1, -5, 0, 3, MAX - 6])
        span = rng.randrange(0, 6)
        hi0 = min(MAX, lo0 + span) if rng.randrange(4) else max(low, lo0 - rng.randrange(0, 3))
        twice = rng.choice([False, False, True])
        lines += [f"  var lo = {lo0 if lo0 >= 0 else '(0 - ' + str(-lo0) + ')' if lo0 > low else '(0 - 9223372036854775807 - 1)'}",
                  f"  var hi = {hi0 if hi0 >= 0 else '(0 - ' + str(-hi0) + ')' if hi0 > low else '(0 - 9223372036854775807 - 1)'}",
                  "  var steps = 0", "  while lo < hi {", "    steps = steps + 1", "    print(hi)", "    lo = lo + 1",
                  "    hi = hi - 1"] + (["    hi = hi - 1"] if twice else []) + ["  }", "  print(steps)", "  print(hi - lo)"]
        lo, hi, steps = lo0, hi0, 0
        while lo < hi:
            steps += 1
            output.append(hi)
            lo += 1
            hi -= 1
            if twice:
                if hi - 1 < low:
                    panic = "integer overflow in subtraction"
                    break
                hi -= 1
        if not panic:
            output.append(steps)
            output.append(hi - lo)
    elif kind == "switch":
        # a branch on a value that the loop does not write: the loop runs in two copies and fails where it did
        n = rng.choice([3, 8, 64, 90])
        flags = rng.sample([True, False], 2)
        scale = rng.choice([1, 3, 1 << 56])
        base = rng.randrange(0, 3)
        lines = ["fn run(flag: Bool, xs: view List<Int>, m: Int) -> Int {", "  var s = 0", "  var k = 0", "  while k < m {",
                  f"    let v = xs.at(k + {base})", f"    if flag {{ s = s + v * {scale} }} else {{ s = s - v }}",
                  "    k = k + 1", "  }", "  return s", "}", "fn main() {", "  var xs = List<Int>.new()",
                  f"  for k in 0..{n} {{ xs.push(k * 5 - 7) }}", "  let m = xs.len() - 1"]
        for flag in flags:
            lines.append(f"  print(run(xs.len() % 2 == {1 if flag else 0}, xs, m))")
        xs = [k * 5 - 7 for k in range(n)]
        for flag in flags:
            on = (n % 2 == 1) if flag else (n % 2 == 0)
            total = 0
            for k in range(n - 1):
                if not 0 <= k + base < n:
                    panic = BOUNDS
                    break
                v = xs[k + base]
                if on:
                    if not -MAX - 1 <= v * scale <= MAX:
                        panic = "integer overflow in multiplication"
                        break
                    total += v * scale
                else:
                    total -= v
                if not -MAX - 1 <= total <= MAX:
                    panic = "integer overflow in " + ("addition" if on else "subtraction")
                    break
            if panic:
                break
            output.append(total)
    elif kind == "mag":
        # sums of products of a loop counter and a value: bounded (no overflow checks) only when the guard holds
        shift = rng.choice([0, 3, 20, 27, 28, 31, 32])
        m = rng.choice([70, 100, 130])
        every = rng.choice([1, 9, 40])
        lines += ["  var xs = List<Int>.new()", f"  for k in 0..{m} {{ xs.push(k) }}", "  let m = xs.len()",
                  f"  let i = xs.at(0) + {1 << shift}", "  var s = 0", "  var k = 0", "  while k < m {",
                  "    let t = (i + k) * (i + k + 1) / 2", "    s = s + t",
                  f"    if k % {every} == 0 {{ print(s) }}", "    k = k + 1", "  }", "  print(s)"]
        i, s = 1 << shift, 0
        for k in range(m):
            a = (i + k) * (i + k + 1)
            if a > MAX:
                panic = "integer overflow in multiplication"
                break
            s += a // 2
            if s > MAX:
                panic = "integer overflow in addition"
                break
            if k % every == 0:
                output.append(s)
        if not panic:
            output.append(s)
    else:
        count = rng.randrange(0, 7)
        step = rng.randrange(1, 4)
        lines += ["  var acc = 0", "  var k = 0", f"  while k < {count} {{", f"    acc = acc * 2 + k * {step}",
                  "    print(acc)", "    k = k + 1", "  }", "  print(acc)"]
        acc = 0
        for k in range(count):
            acc = acc * 2 + k * step
            output.append(acc)
        output.append(acc)
    lines += ['  print("done")', "}", ""]
    if not panic:
        output.append("done")
    stdout = "".join(f"{v}\n" for v in output).encode()
    return "\n".join(lines), (101 if panic else 0, stdout, f"panic: {panic}".encode() if panic else b"")


def generate(seed):
    rng = random.Random(seed)
    kind = CASES[seed % len(CASES)]
    if kind in LOOP_CASES:
        return generate_loop(seed, kind)
    n = rng.randrange(1, 12)
    x, y, delta = rng.choices(range(-20, 21), k=3)
    swap = rng.choice([True, False])
    step = "p.x = old.y; p.y = add(old.x, i)" if swap else "p.y = old.x; p.x = add(old.y, i)"
    # A whole Pair copy in a loop can send --direct back through IR.
    # Also exercise the AST emitter by snapshotting just the scalar fields.
    snapshot = "let old = p"
    if n % 2:
        snapshot = "let old_x = p.x; let old_y = p.y"
        step = step.replace("old.", "old_")
    lines = [f"""struct Pair {{ x: Int, y: Int }}
fn add(a: Int, b: Int) -> Int {{ return a + b }}
fn sub(a: Int, b: Int) -> Int {{ return a - b }}
fn mul(a: Int, b: Int) -> Int {{ return a * b }}
fn shrink(xs: mut List<Int>) {{ xs.clear() }}
fn main() {{
  var p = Pair {{ x: {x}, y: {y} }}
  for i in 0..{n} {{
    {snapshot}
    if i % 2 == 0 {{ {step} }} else {{ p.x = add(p.x, {delta}) }}
  }}
  print(p.x)
  print(p.y)"""]
    for i in range(n):
        if i % 2 == 0:
            x, y = (y, x + i) if swap else (y + i, x)
        else:
            x += delta
    output = [x, y]
    panic = None
    if kind in ("max", "overflow"):
        cmp = "<" if kind == "max" else "<="
        lines.append(f"""  var i = {MAX - n}
  while i {cmp} {MAX} {{
    if i < 0 {{ break }}
    print(i)
    i = add(i, 1)
  }}""")
        output.extend(range(MAX - n, MAX + (kind == "overflow")))
        if kind == "overflow":
            panic = "integer overflow in addition"
    elif kind in ("sub", "mul"):
        if kind == "sub":
            a, b = -MAX, rng.randint(1, 3)
        else:
            b = max(2, n)
            a = MAX // b + rng.randint(0, 1)
        lines.append(f"  print({kind}({a}, {b}))")
        result = a - b if kind == "sub" else a * b
        if -MAX - 1 <= result <= MAX:
            output.append(result)
        else:
            panic = "integer overflow in " + ("subtraction" if kind == "sub" else "multiplication")
    else:
        if kind == "empty":
            n = 0
        xs = rng.choices(range(-99, 100), k=n)
        if kind == "array":
            lines.append("  var xs = [" + ", ".join(map(str, xs)) + "]")
        else:
            lines.append("  var xs = List<Int>.new()")
            lines.extend(f"  xs.push({v})" for v in xs)
        lines.append("  let n = xs.len()")
        start = -rng.randint(1, 3) if kind == "negative" else 0
        stop = "n"
        limit = n
        if kind in ("past", "empty", "array"):
            limit += rng.randint(0, 1) if kind == "array" else 1
            stop = str(limit) if kind == "array" else "n + 1"
        elif kind == "other":
            lines.extend(["  var ys = List<Int>.new()", f"  for j in 0..{n + 1} {{ ys.push(j) }}"])
            limit, stop = n + 1, "ys.len()"
        elif kind == "safe" and rng.randrange(2):
            stop = "xs.len()"
        use_for = kind == "skip" or (kind not in ("after", "reset") and rng.randrange(2))
        if use_for:
            lines.append(f"  for i in {start}..{stop} {{")
        else:
            lines.extend([f"  var i = {start}", f"  while i < {stop} {{"])
        pivot = rng.randrange(max(1, n))
        action = {
            "stale": rng.choice(["shrink(xs)", "xs.clear()"]),
            "grow": "xs.push(i)", "skip": "continue", "reset": "i = -1",
        }.get(kind)
        if action:
            lines.append(f"    if i == {pivot} {{ {action} }}")
        if kind == "after":
            lines.append("    i = i + 1")
        offset = rng.choice([-1, 1, 2]) if kind == "offset" else 0
        idx = f"add(i, {offset})" if offset else "i"
        store = rng.randrange(2)
        if store:
            lines.append(f"    xs.set({idx}, add(p.x, i))")
        lines.append(f"    print(xs.at({idx}))")
        if not use_for and kind != "after":
            lines.append("    i = i + 1")
        lines.append("  }")
        for i in range(start, limit):
            if i == pivot:
                if kind == "skip":
                    continue
                if kind == "stale":
                    xs.clear()
                if kind == "grow":
                    xs.append(i)
                if kind == "reset":
                    i = -1
            i += kind == "after"
            j = i + offset
            if not 0 <= j < len(xs):
                panic = BOUNDS
                break
            if store:
                xs[j] = x + i
            output.append(xs[j])
    lines.extend(['  print("done")', '}', ''])
    if not panic:
        output.append("done")
    stdout = "".join(f"{v}\n" for v in output).encode()
    return "\n".join(lines), (101 if panic else 0, stdout, f"panic: {panic}".encode() if panic else b"")


def strip_detail(text):
    """The direct emitter prints the short bounds message; the default route adds the index and the length."""
    return re.sub(rb"(index out of range): index -?\d+, length \d+", rb"\1", text)


def check(seed, driver):
    source, expected = generate(seed)
    env = os.environ.copy()
    for mode in MODES[1:-1]:
        env.pop("YERUX_" + mode, None)
    changed = set()
    with tempfile.TemporaryDirectory() as tmp:
        src, exe = Path(tmp) / "case.yx", Path(tmp) / "case"
        src.write_text(source)
        for mode in MODES:
            cmd = [driver, "build", src, "-o", exe]
            flags = env.copy()
            if mode == "direct":
                cmd.append("--direct")
            elif mode != "default":
                flags["YERUX_" + mode] = "1"
            try:
                exe.unlink(missing_ok=True)
                subprocess.run(cmd, env=flags, capture_output=True, check=True, timeout=30)
                if mode == "default":
                    baseline = exe.read_bytes()
                # Identical bytes can mean a legitimate IR fallback. Always run
                # the executable and check the oracle and full diagnostics.
                elif baseline != exe.read_bytes():
                    changed.add(mode)
                proc = subprocess.run([exe], capture_output=True, timeout=3)
                # a failed index also names the index and the length: the oracle checks the kind of panic
                line = re.sub(rb"(index out of range): index -?\d+, length \d+$", rb"\1", proc.stderr.partition(b"\n")[0])
                actual = (proc.returncode, proc.stdout, line)
                if actual != expected or (not expected[0] and proc.stderr):
                    raise ValueError(f"expected {expected!r}, got {actual!r}")
                if mode == "default":
                    stderr = proc.stderr
                elif strip_detail(proc.stderr) != strip_detail(stderr):
                    raise ValueError(f"stderr {proc.stderr!r} differs from default {stderr!r}")
            except (ValueError, subprocess.SubprocessError) as err:
                raise SystemExit(f"FAIL seed={seed} mode={mode} {err} {getattr(err, 'stderr', '')}\n{source}") from err
    return expected[2].decode() or "ok", changed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seed", type=int, default=0)
    parser.add_argument("--count", type=int, default=len(CASES))
    parser.add_argument("-j", type=int, default=1)
    args = parser.parse_args()
    if args.count < 1 or args.j < 1:
        parser.error("count and jobs must be positive")
    driver = os.getenv("YERUX_BIN") or os.getenv("YERUX") or ROOT / "target/selfhost-native/yerux-self"
    counts, changed = Counter(), Counter()
    with ThreadPoolExecutor(args.j) as pool:
        seeds = range(args.seed, args.seed + args.count)
        for outcome, differences in pool.map(lambda seed: check(seed, driver), seeds):
            counts[outcome] += 1
            changed.update(differences)
    print(f"PASS {args.count} cases x {len(MODES)} modes", dict(counts))
    for mode in MODES[1:-1]:
        print(f"YERUX_{mode}=1 changed {changed[mode]} binaries")
    print(f"--direct differed from default in {changed['direct']}/{args.count} binaries")


if __name__ == "__main__":
    main()
