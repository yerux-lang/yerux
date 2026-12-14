#!/usr/bin/env python3
"""List PE build outcomes for runtime goldens and standalone programs, without starting a VM."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import subprocess
import tempfile

from windows_bundle import (ROOT, add_compiler_arguments, build_command, compiler_command,
                            compiler_env, pe_rejection)


def corpus():
    sources = sorted((ROOT / "tests").glob("*.yx"))
    for source in sources:
        expected = ROOT / "tests/expected" / (source.stem + ".out")
        if expected.exists() and expected.with_suffix(".code").exists():
            yield "golden", source.relative_to(ROOT)
    for source in sorted((ROOT / "examples").rglob("*.yx")):
        if re.match(r"e[0-9]", source.name):
            continue  # intentional compile-error examples
        if re.search(rb"^(?:pub )?fn main\s*\(", source.read_bytes(), re.MULTILINE):
            yield "example", source.relative_to(ROOT)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    add_compiler_arguments(parser)
    parser.add_argument("--match", help="only audit sources matching this regular expression")
    parser.add_argument("-j", type=int, default=4)
    args = parser.parse_args()
    compiler = compiler_command(parser, args)
    env = compiler_env()
    items = [(suite, source) for suite, source in corpus()
             if not args.match or re.search(args.match, str(source))]
    if not items:
        parser.error("no sources match")

    with tempfile.TemporaryDirectory(prefix="yerux-pe-audit-") as directory:
        def build(item):
            index, (suite, source) = item
            output = Path(directory) / f"{index}.exe"
            try:
                result = subprocess.run(
                    build_command(compiler, source, output),
                    cwd=ROOT, env=env, capture_output=True, timeout=90,
                )
            except subprocess.TimeoutExpired:
                return suite, source, "timeout", "build exceeded 90 seconds"
            if result.returncode == 0:
                output.unlink()
                return suite, source, "built", ""
            lines = result.stderr.decode(errors="replace").splitlines()
            message = next(iter(lines), f"exit {result.returncode}")
            reason = pe_rejection(lines)
            if reason:
                return suite, source, reason, message
            return suite, source, "other build error", message

        with ThreadPoolExecutor(args.j) as pool:
            totals = Counter()
            for suite, source, result, detail in pool.map(build, enumerate(items)):
                totals[suite, result] += 1
                print(f"{suite}\t{source}\t{result}\t{detail}")
            for (suite, result), count in sorted(totals.items()):
                print(f"total\t{suite}\t{result}\t{count}")
            return int(any(result in ("other build error", "timeout") for _, result in totals))


if __name__ == "__main__":
    raise SystemExit(main())
