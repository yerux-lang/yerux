#!/usr/bin/env python3
"""Cross-build the portable Windows VM corpus with selfhost and run it under Wine."""

import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from windows_vm_corpus import EXPECTED, POSIX, ROOT


def check_case(driver, wine, source, directory, env):
    directory.mkdir()
    if source.stem == "std_config":
        (directory / "tests").mkdir()
        shutil.copyfile(source.with_suffix(".toml"), directory / "tests/std_config.toml")
    exe = directory / (source.stem + ".exe")
    build = subprocess.run(
        [driver, "build", source.relative_to(ROOT), "--target", "windows", "-o", exe],
        cwd=ROOT, env=env, capture_output=True, timeout=60,
    )
    if build.returncode:
        lines = (build.stderr + build.stdout).decode(errors="replace").splitlines()
        return "build", "; ".join(lines[:3]) or f"exit {build.returncode}"
    args = source.with_suffix(".args")
    stdin = source.with_suffix(".stdin")
    golden = EXPECTED / source.stem
    run = subprocess.run(
        [wine, exe, *(args.read_text().splitlines() if args.exists() else [])],
        input=stdin.read_bytes() if stdin.exists() else b"",
        cwd=directory, env=env, capture_output=True, timeout=60,
    )
    code = int(golden.with_suffix(".code").read_text())
    stderr = golden.with_suffix(".stderr")
    if run.returncode != code:
        return "run", f"exit {run.returncode}, expected {code}; {run.stderr[:200]!r}"
    if run.stdout != golden.with_suffix(".out").read_bytes():
        return "run", f"stdout differs: {run.stdout[:200]!r}"
    if stderr.exists() and run.stderr != stderr.read_bytes():
        return "run", f"stderr differs: {run.stderr[:200]!r}"
    return "pass", ""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("driver", type=Path)
    parser.add_argument("--wine", default=os.getenv("WINE") or shutil.which("wine") or shutil.which("wine64"))
    parser.add_argument("--match", help="only run cases with this substring in their name")
    parser.add_argument("--jobs", type=int, default=1, help="number of concurrent cases")
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    if not args.wine:
        parser.error("Wine is required (use --wine or WINE)")
    driver = args.driver.resolve(strict=True)
    wine = shutil.which(args.wine)
    if not wine:
        parser.error(f"cannot run Wine at {args.wine}")
    wine = Path(wine).absolute()
    env = {**os.environ, "WINEDEBUG": os.getenv("WINEDEBUG", "-all"), "YX_IO_TEST": "hello_env"}
    # Wine uses the Unix locale when decoding arguments to build the UTF-16 command line.
    env["LC_ALL"] = "C.UTF-8"
    subprocess.run([wine, "cmd", "/c", "exit"], env=env, check=True, timeout=60)
    counts = Counter()
    excluded = 0
    sources = []
    for source in sorted((ROOT / "tests").glob("*.yx")):
        name = source.stem
        if not all((EXPECTED / (name + ext)).exists() for ext in (".out", ".code")):
            continue
        if args.match and args.match not in name:
            continue
        if name in POSIX:
            excluded += 1
            continue
        sources.append(source)
    with tempfile.TemporaryDirectory(prefix="yerux-pe-corpus-") as tmp:
        def run_case(source):
            try:
                outcome, detail = check_case(driver, wine, source, Path(tmp) / source.stem, env)
            except subprocess.TimeoutExpired as error:
                outcome, detail = "timeout", f"{error.cmd[0]} exceeded {error.timeout}s"
            return source.stem, outcome, detail

        with ThreadPoolExecutor(max_workers=args.jobs) as pool:
            for name, outcome, detail in pool.map(run_case, sources):
                counts[outcome] += 1
                if detail:
                    print(f"{outcome.upper()} {name} {detail}", flush=True)
    total = sum(counts.values())
    if not total:
        parser.error("no matching corpus programs")
    passed = counts["pass"]
    print(f"selfhost PE Wine corpus: {passed}/{total} ({passed / total:.1%}), "
          f"{counts['build']} build failures, {counts['run']} run failures, "
          f"{counts['timeout']} timeouts; {excluded} POSIX-only goldens excluded")
    return 0 if total == passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
