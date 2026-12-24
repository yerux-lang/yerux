#!/usr/bin/env bash
# Check that local inline Markdown links point to existing paths.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
python3 - "$root" <<'PY'
from pathlib import Path
import re
import sys
from urllib.parse import unquote, urlsplit

root = Path(sys.argv[1])
link = re.compile(r'!?\[[^\]]*\]\(\s*(<[^>]+>|[^)]+?)\s*\)')
errors = []
for source in sorted(root.rglob('*.md')):
    if any(part in {'.git', 'target', '.worktrees', 'node_modules'} for part in source.relative_to(root).parts):
        continue
    # This Markdown file is input data for the mdconv example, not repository documentation.
    if source.relative_to(root).as_posix() == 'examples/real/mdconv/sample.md':
        continue
    text = source.read_text(encoding='utf-8')
    # Links inside fenced code samples are examples, not document navigation.
    text = re.sub(r'^\s*(```|~~~).*?^\s*\1\s*$', '', text, flags=re.M | re.S)
    for match in link.finditer(text):
        raw = match.group(1).strip()
        if raw.startswith('<') and raw.endswith('>'):
            raw = raw[1:-1]
        target = raw.split(None, 1)[0]
        parsed = urlsplit(target)
        if parsed.scheme or target.startswith('//') or not parsed.path:
            continue
        path = unquote(parsed.path)
        resolved = (source.parent / path).resolve()
        if not resolved.exists():
            line = text.count('\n', 0, match.start()) + 1
            errors.append(f'{source.relative_to(root)}:{line}: missing {path!r}')
if errors:
    print('\n'.join(errors), file=sys.stderr)
    print(f'docs_links: {len(errors)} broken local link(s)', file=sys.stderr)
    sys.exit(1)
print('docs_links: all local Markdown links resolve')
PY
