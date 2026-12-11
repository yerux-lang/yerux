#!/usr/bin/env python3
"""Inventory the first native selfhost build rejection for each runnable source."""

import argparse
import csv
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parent.parent
MAIN = re.compile(rb"(?m)^\s*(?:pub\s+)?fn\s+main\s*\(")
CHECK_ERROR = re.compile(rb"(?m)^\s*//\s*mode:\s*check-error\b")
LOWER = re.compile(r"(?m)^lower: unsupported: (.+)$")


def corpus():
    tracked = subprocess.check_output(
        ["git", "ls-files", "-z", "--", "tests", "examples"], cwd=ROOT,
    )
    for filename in tracked.split(b"\0"):
        if not filename.endswith(b".yx"):
            continue
        source = ROOT / os.fsdecode(filename)
        if re.match(r"e\d", source.stem):
            continue
        if source.parent == ROOT / "tests":
            if (ROOT / "tests/expected" / f"{source.stem}.err").is_file():
                continue
        elif not source.is_relative_to(ROOT / "examples"):
            continue
        text = source.read_bytes()
        if not CHECK_ERROR.search(text) and (source.parent == ROOT / "tests" or MAIN.search(text)):
            yield source


def compile_one(driver, source, output, timeout):
    output.unlink(missing_ok=True)
    try:
        result = subprocess.run(
            [driver, "build", str(source), "-o", str(output)],
            cwd=ROOT, env={**os.environ, "YERUX_CC": "/no/existe"},
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8",
            errors="replace", timeout=timeout, check=False,
        )
    except subprocess.TimeoutExpired:
        return "timeout", f"build exceeded {timeout:g}s"
    if result.returncode == 0 and output.is_file():
        with output.open("rb") as binary:
            if binary.read(4) == b"\x7fELF":
                return "ok", ""
        return "other", "build output is not ELF"
    match = LOWER.search(result.stdout)
    if match:
        return "lower", match.group(1).strip()
    first = next((line.strip() for line in result.stdout.splitlines() if line.strip()), "")
    return "other", first or f"exit {result.returncode} with no diagnostic"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("driver", type=lambda path: Path(path).resolve(), help="path to yerux-self")
    parser.add_argument("sources", nargs="*", type=Path, help="optional files for a targeted recheck")
    parser.add_argument("--timeout", type=float, default=60, help="seconds allowed per build")
    args = parser.parse_args()
    sources = [source.resolve() for source in args.sources] if args.sources else corpus()
    writer = csv.writer(sys.stdout, delimiter="\t", lineterminator="\n")
    writer.writerow(("source", "status", "first_diagnostic"))
    with tempfile.TemporaryDirectory(prefix="yerux-native-gaps-") as work:
        output = Path(work) / "program"
        for source in sources:
            status, diagnostic = compile_one(args.driver, source.relative_to(ROOT), output, args.timeout)
            writer.writerow((source.relative_to(ROOT), status, diagnostic))
            sys.stdout.flush()


if __name__ == "__main__":
    main()
