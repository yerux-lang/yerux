#!/usr/bin/env python3
"""Shrink a program on which the Rust and selfhost compilers disagree, keeping the same kind of disagreement.

    python3 tools/fuzz/reduce_selfhost.py case.yx [-o reduced.yx] [--loose]

The program is cut by lines (delta debugging), then by tokens, as long as `fuzz_selfhost.inspect_case` gives the same
kind and the same two first messages (`--loose`: only the same kind). The result is written to `-o` or printed.
"""

import argparse
import os
from pathlib import Path
import re
import shutil
import sys

import fuzz_selfhost


def signature(outcome, loose):
    kind, messages, _ = outcome
    return kind if loose else (kind, tuple(messages))


def reduce(source, same, budget):
    """Smallest source found for which `same(source)` holds, trying at most `budget` candidates."""
    tried = 0

    def holds(candidate):
        nonlocal tried
        if tried >= budget or candidate == source:
            return False
        tried += 1
        return same(candidate)

    # lines, in chunks that shrink: a chunk of lines goes first, single lines last
    lines = source.split("\n")
    chunk = max(len(lines) // 2, 1)
    while chunk >= 1:
        at = 0
        while at < len(lines):
            candidate = lines[:at] + lines[at + chunk:]
            text = "\n".join(candidate)
            if holds_text(holds, text):
                source, lines = text, candidate
            else:
                at += chunk
        chunk //= 2
    # tokens (and the spaces between them), again in shrinking chunks
    tokens = re.findall(r"\s+|\w+|\"(?:[^\"\\\n]|\\.)*\"|[^\w\s]", source)
    chunk = max(len(tokens) // 4, 1)
    while chunk >= 1:
        at = 0
        while at < len(tokens):
            candidate = tokens[:at] + tokens[at + chunk:]
            text = "".join(candidate)
            if holds_text(holds, text):
                source, tokens = text, candidate
            else:
                at += chunk
        chunk //= 2
    return source


def holds_text(holds, text):
    return holds(text)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("file", type=Path)
    parser.add_argument("-o", "--output", type=Path)
    parser.add_argument("--yerux", type=Path, default=os.environ.get("YERUX", fuzz_selfhost.ROOT / "target/release/yerux"))
    parser.add_argument("--selfhost", type=Path,
                        default=os.environ.get("YERUX_SELFHOST", fuzz_selfhost.ROOT / "target/selfhost/yerux-self"))
    parser.add_argument("--cc", default=os.environ.get("YERUX_CC", "cc"))
    parser.add_argument("--timeout", type=float, default=20)
    parser.add_argument("--runtime-timeout", type=float, default=3)
    parser.add_argument("--budget", type=int, default=2000, help="most candidates to try")
    parser.add_argument("--loose", action="store_true", help="keep only the kind of disagreement, not the messages")
    options = parser.parse_args()
    rust, selfhost = (path.resolve() for path in (options.yerux, options.selfhost))
    cc = Path(shutil.which(options.cc)).resolve()

    def classify(source):
        return fuzz_selfhost.inspect_case(source, rust, selfhost, cc, options.timeout, options.runtime_timeout)

    source = options.file.read_text(encoding="utf-8")
    wanted = signature(classify(source), options.loose)
    kind = wanted if options.loose else wanted[0]
    if str(kind).startswith("matched-"):
        print("the compilers agree on this program: nothing to reduce", file=sys.stderr)
        return 1
    reduced = reduce(source, lambda text: signature(classify(text), options.loose) == wanted, options.budget)
    if options.output:
        options.output.write_text(reduced, encoding="utf-8")
    else:
        sys.stdout.write(reduced)
    print(f"{kind}: {len(source)} -> {len(reduced)} bytes", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
