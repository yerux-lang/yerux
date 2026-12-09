#!/usr/bin/env bash
# Compare public std.* function signatures against the checked-in API snapshot.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/gen_api.py --check
echo "api_check: public std.* API matches snapshot"
