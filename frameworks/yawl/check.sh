#!/usr/bin/env bash
# Test the library and run the local examples without starting listeners.
set -euo pipefail
cd "$(dirname "$0")"
yerux test src
for manifest in examples/*/yerux.toml; do
  (
    cd "${manifest%/yerux.toml}"
    if [[ -d tests ]]; then yerux test src tests; else yerux test src; fi
    yerux run src/main.yx
  )
done
