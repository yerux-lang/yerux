#!/usr/bin/env python3
"""Differentially run randomized stdlib APIs through three Yerux frontends."""
import argparse
import os
import random
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RUST = Path(os.environ.get("YERUX_RUST", ROOT / "target/release/yerux"))
SELF = Path(os.environ.get("YERUX_SELF", ROOT / "target/selfhost/yerux-self"))
I64_MIN, I64_MAX = -(1 << 63), (1 << 63) - 1


def lit(value):
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"').replace("{", "{{").replace("}", "}}").replace("\n", "\\n").replace("\r", "\\r").replace("\t", "\\t") + '"'


def gen_case(rng, index, long=False):
    kinds = ("string", "list", "map", "option", "json", "fmt", "time", "cli", "int_range", "float", "char", "bytes", "sort_rank")
    kind = kinds[index % len(kinds)]
    if kind == "string":
        value = rng.choice(["", "a", "é", "東京", "🙂", "a,,b", "line\nfeed", "x" * rng.randrange(0, 12), "x" * rng.randrange(128, 513) if long else ""])
        needle = rng.choice(["", "a", "é", "🙂", ",", "missing"])
        repl = rng.choice(["", "Z", "ø"])
        body = f'''  var s = String.from({lit(value)})
  print(s.len())
  print(s.find({lit(needle)}))
  print(s.contains({lit(needle)}))
  print(s.replace({lit(needle)}, {lit(repl)}))
  let parts = s.split({lit(needle if needle else ",")})
  print(parts.len())
  print(parts.join("|"))
'''
    elif kind == "list":
        vals = [rng.choice([I64_MIN, I64_MAX, -1, 0, 1, rng.randint(-100, 100)]) for _ in range(rng.randrange(16, 65) if long else rng.randrange(0, 8))]
        body = "  var xs = List<Int>.new()\n" + "".join(f"  xs.push({v})\n" for v in vals)
        body += "  print(xs.len())\n"
        if vals:
            body += "  print(xs.get(0))\n  print(xs.get(xs.len() - 1))\n"
        body += f"  print(xs.contains({rng.choice(vals) if vals else 0}))\n"
    elif kind == "map":
        keys = rng.sample(["", "a", "é", "東京", "🙂", "zero", "key"], rng.randrange(1, 5))
        body = "  var m = Map<String, Int>.new()\n"
        for key in keys:
            val = rng.choice([I64_MIN, I64_MAX, -1, 0, 1, rng.randint(-100, 100)])
            body += f"  m.insert(String.from({lit(key)}), {val})\n"
        query = rng.choice(keys + ["absent"])
        body += f"  print(m.len())\n  print(m.contains({lit(query)}))\n  print(m.get_or({lit(query)}, 77))\n"
    elif kind == "option":
        value = rng.choice([I64_MIN, I64_MAX, -1, 0, 1, rng.randint(-100, 100)])
        body = f"  let value: Option<Int> = {'Option.Some(' + str(value) + ')' if rng.randrange(2) else 'Option.None'}\n"
        body += "  print(value.is_some())\n  print(value.is_none())\n  print(value.unwrap_or(77))\n"
    elif kind == "json":
        value = rng.choice(['{"x":1,"x":"é","ok":true}', '[null,false,3.5,"🙂"]', '"line\\nfeed"', '{}', '[]'])
        body = f'''  match json.parse(String.from({lit(value)})) {{
    Ok(v) => {{ print(json.type_name(v)); print(json.to_string(v)); print(json.to_pretty(v)) }}
    Err(e) => {{ print("error"); print(e.offset) }}
  }}
'''
    elif kind == "fmt":
        n = rng.choice([0, -1, I64_MIN, I64_MAX, rng.randint(-99999, 99999)])
        f = rng.choice([0.0, -1.25, 3.14159, 99.995])
        body = f'''  print(fmt.hex({n}))
  print(fmt.bin({n}))
  print(fmt.group({n}, "_"))
  print(fmt.fixed({f}, {rng.randrange(0, 5)}))
  print(fmt.bytes_human({abs(n) if n != I64_MIN else 1 << 62}))
'''
    elif kind == "time":
        n = rng.randrange(0, 100000)
        body = f'''  let d = time.millis({n})
  print(time.as_nanos(d))
  print(time.as_secs_float(d))
  print(time.format(d))
  match time.checked_add(d, time.seconds(2)) {{ Some(x) => {{ print(time.as_millis(x)) }}, None => {{ print("overflow") }} }}
'''
    elif kind == "cli":
        val = str(rng.randrange(-1000, 1001))
        body = f'''  var cmd = cli.command("fuzz", "case")
  cli.add_flag(cmd, cli.short_flag("verbose", "v", "verbose"))
  cli.add_flag(cmd, cli.option("count", "N", "count"))
  var argv = List<String>.new()
  argv.push(String.from("--verbose"))
  argv.push(String.from("--count={val}"))
  argv.push(String.from("tail"))
  let m = cli.parse(cmd, argv)
  print(cli.ok(m)); print(cli.has(m, "v")); print(cli.value_int_or(m, "count", -7))
  print(cli.positionals(m).len()); print(cli.usage(cmd))
'''
    elif kind == "int_range":
        val = rng.randrange(-120, 121)
        lo, hi = sorted([rng.randrange(-100, 0), rng.randrange(1, 100)])
        # Casts exercise range checks while staying inside the declared interval.
        val = min(max(val, lo), hi)
        body = f'''  let n: Int<{lo}..{hi}> = {val}
  print(n)
  print(n + 1)
'''
    elif kind == "float":
        x = rng.choice([-0.0, 0.125, -12.75, 1.0e20, 1.0e-9])
        y = rng.choice([0.5, 2.0, -3.25])
        body = f'''  let x: Float = {x}
  let y: Float = {y}
  print(x + y)
  print(x * y)
  print(fmt.fixed(x, {rng.randrange(0, 6)}))
'''
    elif kind == "char":
        cp = rng.choice([0, 10, 65, 233, 0x6771, 0x1F642])
        body = f'''  let c = Char.from_int({cp})
  print(c)
  print(c.to_int())
  var s = String.new()
  s.push_char(c)
  print(s.len())
'''
    elif kind == "bytes":
        value = rng.choice(["", "abc", "é🙂", "nul\\x00x"])
        body = f'''  let bs = fs.string_bytes(String.from({lit(value)}))
  print(bs.len())
  for i in 0..bs.len() {{ print(bs.get(i)) }}
'''
    else:
        vals = [rng.randrange(-20, 21) for _ in range(rng.randrange(32, 129) if long else rng.randrange(0, 12))]
        body = "  var xs = List<Int>.new()\n" + "".join(f"  xs.push({v})\n" for v in vals)
        body += '''  sort.stable(xs)
  print(sort.is_sorted_by(xs, |a: view Int, b: view Int| -> Int { return a.cmp(b) }))
  print(sort.lower_bound(xs, ''' + (str(rng.randrange(-20,21))) + "))\n"
    return kind, f"fn case_{index:04d}() {{\n{body}}}\n"


def build_run(driver, source, native, directory, label):
    src = directory / f"{label}.yx"
    exe = directory / label
    src.write_text(source, encoding="utf-8")
    cmd = [str(driver), "build", str(src)]
    if native:
        cmd.append("--native")
    cmd += ["-o", str(exe)]
    built = subprocess.run(cmd, capture_output=True, text=True, timeout=90)
    if built.returncode:
        return None, f"build rc={built.returncode}: {built.stderr[-1200:]}"
    ran = subprocess.run([str(exe)], capture_output=True, text=True, timeout=90)
    return (ran.returncode, ran.stdout, ran.stderr), None


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--count", type=int, default=200)
    ap.add_argument("--seed", type=int, default=0x59455255)
    ap.add_argument("--out", type=Path, default=Path("/tmp/yerux_fuzz_collections"))
    ap.add_argument("--long", action="store_true", help="use longer strings and collections")
    args = ap.parse_args()
    if args.count < 1:
        ap.error("--count must be positive")
    args.out = args.out.resolve()
    args.out.mkdir(parents=True, exist_ok=True)
    rng = random.Random(args.seed)
    cases = [gen_case(rng, i, args.long) for i in range(args.count)]
    pre = "fn main() {\n"
    all_source = "".join(code for _, code in cases) + pre
    all_source = "import std.json\nimport std.fmt\nimport std.time\nimport std.cli\nimport std.fs\nimport std.sort\n" + all_source
    for i in range(args.count):
        all_source += f'  print("case{i:04d}")\n  case_{i:04d}()\n'
    all_source += "}\n"
    (args.out / "generated.yx").write_text(all_source, encoding="utf-8")
    if not RUST.is_file() or not SELF.is_file():
        print(f"missing compiler: Rust={RUST} selfhost={SELF}")
        return 2
    results = {}
    with tempfile.TemporaryDirectory(prefix="yerux_fuzz_collections_") as tmp:
        td = Path(tmp)
        for label, driver, native in (("rust-c", RUST, False), ("rust-native", RUST, True), ("selfhost-c", SELF, False)):
            results[label], error = build_run(driver, all_source, native, td, label)
            if error:
                print(f"{label}: {error}")
                return 2
    base = results["rust-c"]
    if all(value == base for value in results.values()):
        print(f"fuzz_collections: seed={args.seed}, cases={args.count}, Rust-C/native/selfhost-C agree; 0 divergences")
        return 0
    # Output is tagged before each independent scenario; retain only divergent scenarios as minimal repros.
    def chunks(result):
        rows, current = {}, None
        for line in result[1].splitlines():
            if line.startswith("case") and len(line) == 8:
                current = line
                rows[current] = [line]
            elif current is not None:
                rows[current].append(line)
        return rows
    parsed = {k: chunks(v) for k, v in results.items()}
    divergent = []
    for i in range(args.count):
        tag = f"case{i:04d}"
        signatures = {name: tuple(parsed[name].get(tag, [])) for name in parsed}
        if len(set(signatures.values())) > 1:
            divergent.append(i)
            kind, code = cases[i]
            repro = code + f'fn main() {{ print("{tag}"); case_{i:04d}() }}\n'
            (args.out / f"repro_{tag}.yx").write_text(repro, encoding="utf-8")
            print(f"DIVERGENCE {tag} ({kind}): " + "; ".join(f"{name}={signatures[name]!r}" for name in signatures))
    print(f"fuzz_collections: seed={args.seed}, cases={args.count}, divergences={len(divergent)}, artifacts={args.out}")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
