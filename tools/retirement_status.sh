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

# Phase 4, commit by commit (docs/MIGRATION-3.0.md, "Phase 4: what each commit deletes"): what is still there, and what still blocks it.
present() { local n=0 p; for p in "$@"; do [ -e "$p" ] && n=$((n + 1)); done; echo "$n"; }
pc() { printf '%-52s %5s  %s\n' "$1" "$2" "$3"; }
echo
printf '%-52s %5s\n' "Phase 4 commit (things still present)" "left"
jobs_left=$(grep -cE '^  (rust-legacy|windows-check|windows|rust-archives):' .github/workflows/ci.yml .github/workflows/release.yml | awk -F: '{s+=$2} END {print s+0}')
pc "4.1 CI: the four cargo jobs" "$jobs_left" ""
pc "4.2 Rust-only scripts and rows" "$(present tests/ci_rust.sh tests/disasm_check.sh tests/record_layout.sh tests/a64_all.sh tests/a64_emu.py tests/a64_yx.sh tests/win_smoke.sh tests/lsp.rs tests/project_cli.rs tests/a64_yx/large_conditional.rs tests/tsan_concurrency.sh tests/dist.sh)" "(+ lsp_cargo row, RUST_LINK shim)"
pc "4.3 release/install/bootstrap Rust paths" "$(grep -lE 'YERUX_RELEASE_RUST|YERUX_RELEASE_BIN|--rust\b|YERUX_SELFHOST=0|rust-dist' scripts/release.sh install.sh selfhost/bootstrap.sh selfhost/bootstrap-native.sh tests/native_bin.sh tests/run_one.sh tests/run_all.sh 2>/dev/null | wc -l)" "(files naming them)"
pc "4.4 the Rust code (src/**/*.rs)" "$(git ls-files 'src/*.rs' 'src/**/*.rs' | wc -l)" "(+ Cargo.toml, Cargo.lock)"
pc "4.5 text (README, CONTRIBUTING, bench, ...)" "$(grep -rlE '\bcargo\b|target/release/yerux' README.md CONTRIBUTING.md tests/README.md src/README.md bench tools/fuzz/README.md examples/real/README.md examples/real/frameworkapp/README.md .github/ISSUE_TEMPLATE 2>/dev/null | wc -l)" ""
echo
echo "Blockers before 4.1..4.4 (each is a row of docs/MIGRATION-3.0.md, 'What still blocks Phase 4'):"
ro=$(python3 -I -c 'import re;s=open("tests/run_all.sh").read();m=re.search(r"RUST_ONLY=\"([^\"]*)\"",s);print(m.group(1).strip() if m else "")')
echo "  RUST_ONLY rows:                 ${ro:-none}"
echo "  C backend still in the tree:    $(present src/cgen.rs src/c_runtime.h src/c_selfhost_stage.c) of 3 files (Phase 2, needed by tsan_concurrency and selfhost/bootstrap.sh)"
echo "  version read from Cargo.toml (should be none):   $(grep -lE 'Cargo\.toml' scripts/release.sh tests/dist.sh 2>/dev/null | tr '\n' ' ')"
echo "  Windows host jobs on target/release/yerux: $(grep -lE 'target/release/yerux' tests/win_smoke.sh tests/windows_vm_smoke.sh tests/windows_vm_corpus.py tests/windows_pe_audit.py 2>/dev/null | wc -l) of 4 scripts"
