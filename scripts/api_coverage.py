#!/usr/bin/env python3
"""Report public std.* functions called in tests/ and examples/ source files."""
import argparse
from collections import defaultdict
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parent.parent
API_LINE = re.compile(r"^pkg std\.([\w]+), func ([\w]+)(?:<[^>]*>)?\(")
IMPORT = re.compile(r"^\s*import\s+std\.([\w.]+)(?:\s+as\s+([\w]+))?\s*$", re.M)


def source_files(roots):
    for root in roots:
        path = (ROOT / root).resolve()
        if path.is_file() and path.suffix == ".yx":
            yield path
        elif path.is_dir():
            yield from sorted(p for p in path.rglob("*.yx") if p.is_file())


def code_only(text):
    # Calls in line comments and string literals are descriptions, not coverage.
    text = re.sub(r'"(?:\\.|[^"\\])*"', '""', text)
    return re.sub(r"//.*", "", text)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--api", default="api/yerux1.1.txt", help="API snapshot path")
    parser.add_argument("roots", nargs="*", default=["tests", "examples"], help="source trees or .yx files")
    args = parser.parse_args()
    api = (ROOT / args.api).resolve()
    symbols = []
    for line in api.read_text(encoding="utf-8").splitlines():
        match = API_LINE.match(line)
        if match:
            symbols.append((match.group(1), match.group(2)))
    files = list(source_files(args.roots))
    chunks = []
    for path in files:
        code = code_only(path.read_text(encoding="utf-8", errors="replace"))
        imports = defaultdict(set)
        for import_path, alias in IMPORT.findall(code):
            parts = import_path.split(".")
            module = "_".join(parts)
            imports[module].add(alias or parts[-1])
            imports[module].add(module)
        chunks.append((path, code, imports))
    covered = defaultdict(list)
    for module, name in symbols:
        for path, code, imports in chunks:
            aliases = imports.get(module, set())
            pattern = re.compile(rf"\b(?:{'|'.join(re.escape(alias) for alias in aliases)})\s*\.\s*{re.escape(name)}\s*\(") if aliases else None
            if pattern and pattern.search(code):
                covered[(module, name)].append(path.relative_to(ROOT).as_posix())
    grouped = defaultdict(list)
    for module, name in symbols:
        grouped[module].append(name)
    hit_count = sum(bool(covered[(module, name)]) for module, name in symbols)
    print(f"API coverage: {hit_count}/{len(symbols)} functions called in {len(files)} .yx files")
    for module in sorted(grouped):
        names = grouped[module]
        misses = [name for name in names if not covered[(module, name)]]
        print(f"std.{module}: {len(names) - len(misses)}/{len(names)} covered")
        if misses:
            print("  uncovered: " + ", ".join(misses))


if __name__ == "__main__":
    main()
