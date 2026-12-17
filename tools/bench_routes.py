#!/usr/bin/env python3
"""Build every bench/src program with both x86-64 routes of the selfhost driver and time them (docs/IR-DEFAULT.md).

  python3 tools/bench_routes.py [--runs 7] [--only fib,sieve]

direct = `yerux-self build FILE --direct`, ir = `yerux-self build FILE --native` (the default since 3.1). DIRECT_FLAG= (empty) for a driver older than 3.1, where the direct route was the default. Prints a Markdown table: build time of each
(median of 3 builds), run CPU time of each (median of --runs interleaved runs, user+sys from wait4), the ratio
ir/direct and whether both outputs are equal.
"""
import argparse, os, resource, statistics, subprocess, sys, tempfile, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
YERUX = os.environ.get("YERUX") or os.path.join(ROOT, "target", "selfhost-native", "yerux-self")
SRC = os.path.join(ROOT, "bench", "src")
SKIP = {"concurrency_alloc_pool", "concurrency_alloc_serial", "concurrency_pool", "concurrency_serial", "select"}

def build(src, out, ir):
    cmd = [YERUX, "build", src, "-o", out] + (["--native"] if ir else [os.environ.get("DIRECT_FLAG", "--direct")] if os.environ.get("DIRECT_FLAG", "--direct") else [])
    t = time.perf_counter()
    r = subprocess.run(cmd, capture_output=True, text=True)
    return time.perf_counter() - t, r.returncode, r.stderr

def run(exe):
    before = resource.getrusage(resource.RUSAGE_CHILDREN)
    r = subprocess.run([exe], capture_output=True, timeout=300)
    after = resource.getrusage(resource.RUSAGE_CHILDREN)
    return (after.ru_utime - before.ru_utime) + (after.ru_stime - before.ru_stime), r.stdout, r.returncode

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--runs", type=int, default=7)
    ap.add_argument("--only", default="")
    a = ap.parse_args()
    names = sorted(f[:-3] for f in os.listdir(SRC) if f.endswith(".yx") and f[:-3] not in SKIP)
    if a.only: names = [n for n in names if n in a.only.split(",")]
    tmp = tempfile.mkdtemp()
    print("| program | build direct (ms) | build ir (ms) | run direct (s) | run ir (s) | ir/direct | same output |")
    print("|---|---:|---:|---:|---:|---:|---|")
    for n in names:
        src = os.path.join(SRC, n + ".yx")
        exes, builds = {}, {}
        for ir in (False, True):
            exe = os.path.join(tmp, n + (".ir" if ir else ".direct"))
            times = []
            for _ in range(3):
                t, rc, err = build(src, exe, ir)
                if rc: break
                times.append(t)
            if rc:
                builds[ir] = None; exes[ir] = None
                print(f"| {n} | {'FAIL' if not ir else ''} | {'FAIL' if ir else ''} | | | | build failed: {err.strip().splitlines()[-1] if err.strip() else rc} |")
                break
            builds[ir] = statistics.median(times) * 1000; exes[ir] = exe
        else:
            t = {False: [], True: []}; out = {}
            for _ in range(a.runs):
                for ir in (False, True):
                    s, o, rc = run(exes[ir]); t[ir].append(s); out[ir] = (o, rc)
            d, i = statistics.median(t[False]), statistics.median(t[True])
            print(f"| {n} | {builds[False]:.0f} | {builds[True]:.0f} | {d:.3f} | {i:.3f} | {i / d if d else 0:.2f} | {'yes' if out[False] == out[True] else 'NO'} |")
        sys.stdout.flush()

main()
