#!/usr/bin/env bash
# What is left to retire before 3.0.0 (docs/MIGRATION-3.0.md, "Plan: the exact order to 3.0.0"). Counts only; deletes nothing.
#   tools/retirement_status.sh            the table
#   tools/retirement_status.sh --list     also the files behind each count
cd "$(dirname "$0")/.." || exit 2
list=0; [ "${1:-}" = "--list" ] && list=1
excl=(--exclude-dir=.git --exclude-dir=target --exclude-dir=docs --exclude=CHANGELOG.md --exclude=retirement_status.sh)
row() { # label, command that prints files
  local files n
  files=$(eval "$2")
  n=$(printf '%s' "$files" | grep -c .)
  printf '%-52s %5s\n' "$1" "$n"
  [ "$list" = 1 ] && printf '%s\n' "$files" | sed 's/^/    /'
}
printf '%-52s %5s\n' "src/*.rs files (lines: $(cat src/*.rs src/*/*.rs 2>/dev/null | wc -l))" "$(ls src/*.rs src/*/*.rs 2>/dev/null | wc -l)"
row "files outside docs/ that mention cargo" "grep -rlE '\\bcargo\\b' ${excl[*]} . | sort"
row "files outside docs/ that name target/release/yerux" "grep -rl 'target/release/yerux' ${excl[*]} . | sort"
row "files outside docs/ that name the C backend or cc" "grep -rlE ${excl[*]} -e '--backend-c|YERUX_CC|--keep-c' . | sort"
row "legacy C/Rust scripts (*_c.sh, ci_rust.sh)" "ls tests/*_c.sh tests/ci_rust.sh 2>/dev/null"
ro=$(python3 -I -c 'import re;s=open("tests/run_all.sh").read();m=re.search(r"RUST_ONLY=\"([^\"]*)\"",s);print(len(m.group(1).split()) if m else 0)')
printf '%-52s %5s\n' "rows in RUST_ONLY (skipped by ci.sh)" "$ro"
row "CI jobs that need cargo (ci.yml, release.yml)" "grep -nE '^  (rust-legacy|windows-check|windows|rust-archives):' .github/workflows/*.yml"
printf '%-52s %5s\n' "Cargo.toml / Cargo.lock present" "$(ls Cargo.toml Cargo.lock 2>/dev/null | wc -l)"
