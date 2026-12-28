#!/usr/bin/env python3
"""Targeted fuzz: hostile variants around three past failures must be accepted or rejected with a
`file:line:column` diagnostic, never a crash. Groups: character literals cut anywhere (lexer), compile-time
evaluation that runs out of steps (E-K2) and a module name written where a value or a type goes."""
import argparse
import concurrent.futures
import os
import re
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
YERUX = Path(os.environ.get("YERUX_BIN", ROOT / "target/selfhost-native/yerux-self"))


def lexer_cases():
    literals = ["'a'", "'a''", "'\\n'", "'\\''", "'\\u{1F600}'", "'é'", "'😀'", "''", "'ab'", "'\\q'",
                '"x\\', '"{a', 'r##"x"#', "0x", "1e+", "1.5e"]
    heads = ["", "fn main() { print(", "fn main() {\n  let c = ", "const C: Char = "]
    for head in heads:
        for literal in literals:
            whole = (head + literal).encode()
            for end in range(len(head.encode()) + 1, len(whole) + 1):
                yield whole[:end]
            for tail in (b"\n", b"'", b"\\", b"\x00", b"\xf0", b"\xe2\x82"):
                yield whole + tail


def comptime_cases():
    loops = {
        "spin": "fn spin() -> Int {\n  var i = 0\n  while true { i = (i + 1) % 1000 }\n  return i\n}\n",
        "for": "fn spin() -> Int {\n  var i = 0\n  for k in 0..2000000000 { i = k % 7 }\n  return i\n}\n",
        "nested": "fn spin() -> Int {\n  var i = 0\n  for a in 0..100000 { for b in 0..100000 { i = (a + b) % 9 } }\n  return i\n}\n",
        "recursion": "fn fib(n: Int) -> Int {\n  if n < 2 { return n }\n  return fib(n - 1) + fib(n - 2)\n}\nfn spin() -> Int { return fib(60) }\n",
    }
    uses = ["fn main() { print(comptime spin()) }", "fn main() {\n  let x = comptime spin()\n  print(x)\n}",
            "const X: Int = comptime spin()\nfn main() { print(X) }", "fn main() { print(1 + comptime spin() * 2) }",
            "fn main() {\n  var a = [0; 2]\n  a[0] = comptime spin()\n  print(a[0])\n}"]
    for body in loops.values():
        for use in uses:
            yield (body + use + "\n").encode()


def module_cases():
    uses = [
        "print(fs)", "let x = fs", "let x = fs\n  print(x)", "var x = 1\n  x = fs", "fs = 1", "fs += 1", "fs()", "fs(1)",
        "print(1 + fs)", "print(-fs)", "print(move fs)", "print(fs[0])", "print([fs])", "print((fs, 1))",
        "print(\"{fs}\")", "let a: fs = 1", "let a = fs { x: 1 }", "let a = fs<Int>.new()", "for i in fs { print(i) }",
        "for i in 0..fs { print(i) }", "if fs { print(1) }", "while fs { break }", "match fs { _ => {} }",
        "match Some(1) { Some(_) => {} fs(_) => {} }", "match Some(1) {\n    fs(x) => { print(x) }\n    _ => {}\n  }",
        "match 1 { fs.A => {} _ => {} }", "let f = |x: Int| fs\n  print(f(1))", "assert(fs == 1)",
    ]
    tops = [
        "fn f(a: fs) {}", "fn f() -> fs { return 1 }", "struct S { a: fs }", "enum E { A(fs) }", "type T = fs",
        "const fs: Int = 1", "type fs = Int", "fn f<T: fs>(a: T) {}", "impl fs for Int {}", "impl fs {}",
        "const C: Int = fs", "fn f() { let v = fs }", "trait Q { fn q(view self, a: fs) }",
    ]
    for use in uses:
        yield f"import std.fs\nfn main() {{\n  {use}\n}}\n".encode()
    for top in tops:
        yield f"import std.fs\n{top}\nfn main() {{}}\n".encode()


GROUPS = {"lexer": lexer_cases, "comptime": comptime_cases, "module": module_cases}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("groups", nargs="*", default=list(GROUPS))
    ap.add_argument("-j", type=int, default=4)
    ap.add_argument("--timeout", type=float, default=30.0)
    ap.add_argument("--keep", type=Path, help="directory where the failing sources are written")
    args = ap.parse_args()
    cases = [(group, i, src) for group in args.groups for i, src in enumerate(GROUPS[group]())]
    with tempfile.TemporaryDirectory(prefix="yerux_diagfuzz_") as td:
        def run(case):
            group, i, src = case
            path = Path(td) / f"{group}_{i:04d}.yx"
            path.write_bytes(src)
            try:
                p = subprocess.run([str(YERUX), "check", str(path)], capture_output=True, timeout=args.timeout)
            except subprocess.TimeoutExpired:
                return case, "timeout", ""
            text = p.stderr.decode("utf-8", "replace")
            if p.returncode not in (0, 1) or "panic:" in text:
                return case, f"crash (exit {p.returncode})", text
            located = re.search(re.escape(path.as_posix()) + r":\d+:\d+", text)
            # a file that is not UTF-8 is not read at all: there is no line to point at
            unread = "did not contain valid UTF-8" in text
            if p.returncode == 1 and not unread and "missing `fn main()`" not in text and not located:
                return case, "no file:line:column", text
            return case, "", ""

        with concurrent.futures.ThreadPoolExecutor(max_workers=args.j) as pool:
            failures = [(case, why, text) for case, why, text in pool.map(run, cases) if why]
    print(f"diagnostic_location: {len(cases)} cases, {len(failures)} failures")
    seen = set()
    for (group, i, src), why, text in failures:
        key = (group, why, text.split("\n")[0])
        if key in seen:
            continue
        seen.add(key)
        print(f"FAIL {group} #{i}: {why}: {src[:200]!r}\n{text[:300]}")
        if args.keep:
            args.keep.mkdir(parents=True, exist_ok=True)
            (args.keep / f"{group}_{i}.yx").write_bytes(src)
    return int(bool(failures))


if __name__ == "__main__":
    raise SystemExit(main())
