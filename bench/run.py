#!/usr/bin/env python3
"""Yerux benchmark suite driver.

Builds every benchmark with Yerux, checks that its output matches the saved reference
output, runs each binary N times (interleaved), and writes the selected report. The
saved reference is NOT rebuilt: bench/baseline.json holds the output and times saved
from saved reference measurements, so no external compiler is needed. The compiler is the selfhost driver
(YERUX, default target/selfhost-native/yerux-self).

  python3 bench/run.py [--runs 7] [--only fib,sieve] [--skip-build] [--no-write] [--route default|direct]
  python3 bench/run.py --all --runs 1 --no-write --check     (what tests/bench_default.sh runs)
  python3 bench/run.py --large --no-write

Timing is CPU time (user+sys) taken from wait4() rusage, peak RSS is ru_maxrss.
"""
import argparse, json, math, os, shutil, statistics, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SRC = os.path.join(HERE, "src")
BUILD = os.path.join(HERE, "build")
YERUX = os.environ.get("YERUX") or os.path.join(ROOT, "target", "selfhost-native", "yerux-self")
BASELINE = json.load(open(os.path.join(HERE, "baseline.json")))["benchmarks"]
BENCHES = ["nbody", "fannkuch", "binary-trees", "spectral-norm", "hashmap", "strings", "sort"]
SOURCE_ALIAS = {"strings": "strbuild", "binary-trees": "binary_trees", "spectral-norm": "spectral_norm"}
LARGE = ["examples/real/yxscan/main.yx", "examples/real/minimake/main.yx", "selfhost/yerux-self.yx"]
DESC = {
    "arith": "100M-iteration checked arithmetic loop",
    "fib": "fib(40) recursion (spec asked 38; raised so the run is not ~0.1 s)",
    "sieve": "sieve of Eratosthenes, List<Bool> of 10M",
    "sort": "bottom-up merge sort, 200k List<Int>, 10 rounds",
    "strbuild": "build 8M x (push_str + push_int) = 71 MB string, then byte scan",
    "structs": "1000 Copy-struct particles x 100000 steps (get/step/set by value)",
    "alloc": "6M x (List<Int> of 8 + String) create/drop",
    "matmul": "300x300 flat List<Int> matmul, 5 rounds",
    "nbody": "5-body n-body (List<Float> state, sqrt), 2M steps",
    "fannkuch": "fannkuch redux (10 elements, checksum and maximum flips)",
    "binary-trees": "allocate, traverse and drop boxed binary trees (depths 4 to 18)",
    "spectral-norm": "ten power iterations of a 1500 by 1500 implicit matrix",
    "mandelbrot": "800x600 Mandelbrot, 200 iterations (Float locals)",
    "dot": "dot product of two 1M List<Float>, 200 rounds",
    "hashmap": "200k integer map inserts and lookups",
    "strings": "build 8M x (push_str + push_int) = 71 MB string, then byte scan",
    "textops": "200k rounds of concat, integer formatting, find, split, and join",
    "json": "scan and sum the integer tokens of a generated valid JSON array (100k integers)",
}
# the route `yerux build` takes: the default (the optimizing IR route), or `--direct` (AST straight to ELF)
ROUTE_FLAGS = []
# key -> (label, builder). builder(bench, out) -> argv list
LANGS = [
    ("yn", "Yerux native", lambda b, o: [YERUX, "build", f"{SRC}/{SOURCE_ALIAS.get(b, b)}.yx", *ROUTE_FLAGS, "-o", o]),
]
KEYS = ["ref"] + [k for k, _, _ in LANGS]
LABEL = {"ref": "Saved reference", **{k: l for k, l, _ in LANGS}}


def base(b):
    return BASELINE[SOURCE_ALIAS.get(b, b)]


def build(benches):
    shutil.rmtree(BUILD, ignore_errors=True)
    os.makedirs(BUILD)
    ctime, size = {}, {}
    for b in benches:
        for k, _, mk in LANGS:
            out = os.path.join(BUILD, f"{k}_{b}")
            t = time.perf_counter()
            r = subprocess.run(mk(b, out), capture_output=True, text=True)
            ctime[(b, k)] = time.perf_counter() - t
            if r.returncode != 0:
                sys.exit(f"build failed: {k} {b}\n{r.stderr}")
            size[(b, k)] = os.path.getsize(out)
    return ctime, size


def run_once(path):
    r, w = os.pipe()
    pid = os.fork()
    if pid == 0:
        os.dup2(w, 1); os.close(r); os.close(w)
        os.execv(path, [path])
    os.close(w)
    chunks = []
    while True:
        c = os.read(r, 65536)
        if not c: break
        chunks.append(c)
    os.close(r)
    _, status, ru = os.wait4(pid, 0)
    return b"".join(chunks).decode(), os.waitstatus_to_exitcode(status), ru.ru_utime + ru.ru_stime, ru.ru_maxrss


def large_builds():
    rows = ["## Large program compile time", "",
            "Median wall-clock seconds over three separate native builds.",
            "", "| Program | Yerux native |", "|---|---:|"]
    for source in LARGE:
        times = []
        out = os.path.join(BUILD, "large")
        for _ in range(3):
            start = time.perf_counter()
            result = subprocess.run([YERUX, "build", source, *ROUTE_FLAGS, "-o", out],
                                    capture_output=True, text=True, cwd=ROOT)
            if result.returncode:
                sys.exit(f"native build failed: {source}\n{result.stderr}")
            times.append(time.perf_counter() - start)
        rows.append(f"| `{source}` | {statistics.median(times):.3f} |")
    return rows + [""]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--runs", type=int, default=7)
    ap.add_argument("--only", default="")
    ap.add_argument("--skip-build", action="store_true")
    ap.add_argument("--no-write", action="store_true")
    ap.add_argument("--route", choices=["default", "direct"], default="default",
                    help="default: plain `yerux build FILE`; direct: `yerux build --direct FILE`")
    ap.add_argument("--all", action="store_true", help="every program of bench/src that has a saved reference")
    ap.add_argument("--check", action="store_true",
                    help="fail when a program uses more than 4x the saved reference memory plus 64 MB (a leak)")
    ap.add_argument("--large", action="store_true", help="also time three large multi-module programs")
    ap.add_argument("--langs", default="yn", help="comma-separated: yn")
    ap.add_argument("--report", default=os.path.join(HERE, "RESULTS.md"))
    a = ap.parse_args()
    if a.runs < 1:
        ap.error("--runs must be positive")
    global LANGS, KEYS, LABEL, YERUX, ROUTE_FLAGS
    if a.route == "direct": ROUTE_FLAGS = ["--direct"]
    selected = set(a.langs.split(","))
    LANGS = [entry for entry in LANGS if entry[0] in selected]
    if not LANGS:
        sys.exit("--langs must include yn")
    KEYS = ["ref"] + [k for k, _, _ in LANGS]
    LABEL = {"ref": "Saved reference", **{k: l for k, l, _ in LANGS}}
    if not os.path.isfile(YERUX):
        sys.exit(f"no compiler at {YERUX}: run tools/native_from_seed.sh target/selfhost-native or set YERUX")
    benches = a.only.split(",") if a.only else BENCHES
    if a.all:
        benches = [b for b in sorted(DESC) if b != "strings"]
    unknown = [b for b in benches if SOURCE_ALIAS.get(b, b) not in BASELINE or b not in DESC]
    if unknown: sys.exit(f"no saved reference for: {unknown}")
    if a.skip_build:
        ctime, size = {}, {}
        for b in benches:
            for k in KEYS[1:]:
                size[(b, k)] = os.path.getsize(os.path.join(BUILD, f"{k}_{b}"))
    else:
        ctime, size = build(benches)

    # correctness: all outputs identical to the saved reference output
    expected = {}
    for b in benches:
        outs = {"ref": base(b)["output"]}
        for k in KEYS[1:]:
            o, rc, _, _ = run_once(os.path.join(BUILD, f"{k}_{b}"))
            if rc != 0: sys.exit(f"{k} {b} exited {rc}")
            outs[k] = o
        expected[b] = outs["ref"]
        bad = [k for k in KEYS if outs[k] != outs["ref"]]
        if bad: sys.exit(f"OUTPUT MISMATCH in {b}: {bad}\n{outs}")
        print(f"verified {b}: {outs['ref'].split()}")

    live = KEYS[1:]
    times = {(b, k): [] for b in benches for k in live}
    rss = {(b, k): [] for b in benches for k in live}
    for b in benches:
        times[(b, "ref")] = [base(b)["best_s"], base(b)["median_s"], base(b)["median_s"]]
        rss[(b, "ref")] = [base(b)["rss_mb"] * 1024]
    for i in range(a.runs):
        for b in benches:
            for k in live:
                o, rc, t, m = run_once(os.path.join(BUILD, f"{k}_{b}"))
                assert o == expected[b] and rc == 0
                times[(b, k)].append(t); rss[(b, k)].append(m)
        print(f"run {i+1}/{a.runs} done", flush=True)

    if a.check:
        leaks = []
        for b in benches:
            for k in live:
                used = max(rss[(b, k)]) / 1024
                limit = base(b)["rss_mb"] * 4 + 64
                if used > limit: leaks.append(f"{b}: {used:.0f} MB peak against a {limit:.0f} MB limit")
        if leaks: sys.exit("MEMORY LIMIT EXCEEDED\n" + "\n".join(leaks))
        print("memory within limits for", len(benches), "programs")
    md = ["# Yerux benchmark results", "",
          f"Generated by `bench/run.py` ({a.runs} runs per binary, interleaved). Machine: "
          f"{os.cpu_count()} CPUs, `{subprocess.getoutput('uname -sr')}`. All outputs verified identical to the saved reference output. The reference row uses saved measurements from bench/baseline.json, not a rerun.", "",
          "CPU time = user+sys from `wait4`. `best`/`median` in seconds; `spread` = (max-min)/median over the runs (noise indicator); "
          "ratios are relative to the saved reference baseline (lower is better; ratio of best / ratio of median). RSS = peak resident set (MB).", "",
          "Treat high-spread entries as noisy. Use an idle host for comparisons when possible.", ""]
    ratios = {k: [] for k in KEYS}
    median_ratios = {k: [] for k in KEYS}
    for b in benches:
        md += [f"## {b} - {DESC[b]}", "",
               "| Language | best s | median s | spread | x reference (best) | x reference (median) | RSS MB |", "|---|---|---|---|---|---|---|"]
        cb = min(times[(b, "ref")]); cm = statistics.median(times[(b, "ref")])
        for k in KEYS:
            t = times[(b, k)]; bst = min(t); med = statistics.median(t)
            spread = (max(t) - min(t)) / med * 100 if med else 0
            spread_s = "n/a" if k == "ref" else f"{spread:.0f}%"
            ratios[k].append(bst / cb)
            median_ratios[k].append(med / cm)
            md.append(f"| {LABEL[k]} | {bst:.3f} | {med:.3f} | {spread_s} | {bst/cb:.2f} | {med/cm:.2f} | {statistics.median(rss[(b,k)])/1024:.1f} |")
        md.append("")
    md += ["## Summary (geometric mean of best-time ratio to the saved reference, all benchmarks)", "", "| Language | geomean x reference | worst benchmark |", "|---|---|---|"]
    for k in KEYS:
        g = math.exp(sum(math.log(max(r, 1e-9)) for r in ratios[k]) / len(ratios[k]))
        wi = max(range(len(benches)), key=lambda i: ratios[k][i])
        md.append(f"| {LABEL[k]} | {g:.2f} | {benches[wi]} ({ratios[k][wi]:.2f}x) |")
    md += ["", "## Largest median runtime ratios to the saved reference", ""]
    gaps = {}
    for k in KEYS:
        if k == "ref": continue
        for i, b in enumerate(benches):
            sample = (median_ratios[k][i], k, b)
            if b not in gaps or sample[0] > gaps[b][0]:
                gaps[b] = sample
    for rank, (ratio, k, b) in enumerate(sorted(gaps.values(), reverse=True)[:3], 1):
        md.append(f"{rank}. {b} ({LABEL[k]}, {ratio:.2f}x).")
    md.append("")
    md += ["", "## Binary size and compile time (mean over benchmarks)", "", "| Language | binary size (KB) | compile time (s) |", "|---|---|---|"]
    for k in live:
        s = statistics.mean(size[(b, k)] for b in benches) / 1024
        c = f"{statistics.mean(ctime[(b, k)] for b in benches):.2f}" if ctime else "n/a (--skip-build)"
        md.append(f"| {LABEL[k]} | {s:.0f} | {c} |")
    md.append("")
    text = "\n".join(md)
    if a.large:
        text += "\n" + "\n".join(large_builds())
    print(text)
    if not a.no_write:
        os.makedirs(os.path.dirname(os.path.abspath(a.report)), exist_ok=True)
        with open(a.report, "w") as report:
            report.write(text)


if __name__ == "__main__":
    main()
