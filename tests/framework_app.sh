#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
actual=$(${YERUX_BIN:-target/selfhost-native/yerux-self} run examples/real/frameworkapp/main.yx)
expected=$(cat <<'OUT'
[INFO] GET /health
[INFO] status 200
health: 200 healthy on 8080
[INFO] POST /login
[INFO] status 400
invalid: 400 name: is required
[INFO] POST /login
[INFO] status 200
login: 200 signed in: Ada
[INFO] GET /profile
[INFO] status 200
profile: 200 profile: Ada
OUT
)
if [[ "$actual" != "$expected" ]]; then
  printf 'framework app output mismatch\nexpected:\n%s\nactual:\n%s\n' "$expected" "$actual" >&2
  exit 1
fi
