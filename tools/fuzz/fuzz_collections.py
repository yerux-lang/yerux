#!/usr/bin/env python3
"""Differentially run randomized String/List/Map/Option APIs through three Yerux frontends."""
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
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\r", "\\r").replace("\t", "\\t") + '"'


def gen_case(rng, index):
    kind = ("string", "list", "map", "option")[index % 4]
    if kind == "string":
        value = rng.choice(["", "a", "é", "東京", "🙂", "a,,b", "line\nfeed", "x" * rng.randrange(0, 12)])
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
        vals = [rng.choice([I64_MIN, I64_MAX, -1, 0, 1, rng.randint(-100, 100)]) for _ in range(rng.randrange(0, 8))]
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
    else:
        value = rng.choice([I64_MIN, I64_MAX, -1, 0, 1, rng.randint(-100, 100)])
        body = f"  let value: Option<Int> = {'Option.Some(' + str(value) + ')' if rng.randrange(2) else 'Option.None'}\n"
        body += "  print(value.is_some())\n  print(value.is_none())\n  print(value.unwrap_or(77))\n"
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
    args = ap.parse_args()
    if args.count < 1:
        ap.error("--count must be positive")
    args.out = args.out.resolve()
    args.out.mkdir(parents=True, exist_ok=True)
    rng = random.Random(args.seed)
    cases = [gen_case(rng, i) for i in range(args.count)]
    pre = "fn main() {\n"
    all_source = "".join(code for _, code in cases) + pre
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
