#!/usr/bin/env bash
# Audit tracked remnants of the retired Rust/C compiler implementation.
# Historical docs, benchmark comparisons, language C FFI and explicit removal notes are intentionally retained.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "${1:-}" = "--list" ]; then
  git ls-files 'src/*.rs' 'src/**/*.rs' 'Cargo.toml' 'Cargo.lock' 'tests/*_c.sh' 'tests/ci_rust.sh'
else
  printf 'Tracked Rust implementation / Cargo manifests: '
  git ls-files 'src/*.rs' 'src/**/*.rs' 'Cargo.toml' 'Cargo.lock' | wc -l
  printf 'Legacy backend-specific test scripts: '
  git ls-files 'tests/*_c.sh' 'tests/ci_rust.sh' | wc -l
  echo 'C FFI and historical documentation are not retirement blockers.'
fi
