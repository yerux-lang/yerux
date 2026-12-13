#!/usr/bin/env bash
# The self-hosted checker lists the built-in methods and functions by hand. This asks it about every name the Rust
# compiler accepted when tests/expected/oracle/selfhost_names.json was recorded, and fails when it denies one.
#
#   tests/selfhost_names.sh        YERUX_BIN selects the selfhost driver (default: target/selfhost-native)
#   UPDATE_ORACLE=1 YERUX_RUST=target/release/yerux tests/selfhost_names.sh   re-record the accepted names
set -uo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C.UTF-8
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
ulimit -s 262144 2>/dev/null || true
ROOT="$PWD"; source tests/native_bin.sh
own=$(native_bin) || exit 2
source selfhost/bootstrap.sh
set +e
if ! diff <(bash selfhost/gen_names.sh) selfhost/check/names.yx >&2; then
  echo "selfhost names: selfhost/check/names.yx is stale: run selfhost/gen_names.sh >selfhost/check/names.yx" >&2
  exit 1
fi
python3 -I - "$own" "$tmp" "${YERUX_RUST:-}" <<'PY'
import glob, json, re, subprocess, sys, os
own, tmp, rust = sys.argv[1:4]
oracle = 'tests/expected/oracle/selfhost_names.json'
keywords = set('fn let var if else while for in return break continue match struct enum trait impl import pub true false view mut move self Self spawn defer unsafe const type extern derive as dyn where test comptime parallel scope owned main _'.split())
# called with no prelude in sight: only an invalid program does that
known = {'free': set('mutex_update mutex_with mutex_with_view ok_or rwlock_read rwlock_write'.split())}
receivers = {'String': 'var x = String.from("a")', 'List<Int>': 'var x = List<Int>.new()',
             'List<String>': 'var x = List<String>.new()', 'free': None}

def denied(compiler, source, pattern):
    path = tmp + '/probe.yx'
    open(path, 'w').write(source)
    run = subprocess.run([compiler, 'check', path], capture_output=True, text=True, timeout=300)
    return set(re.findall(pattern, run.stdout + run.stderr))

def head_of(declaration):
    return 'fn main() {\n' + ('' if declaration is None else f'  {declaration}\n')
def call_of(declaration, n):
    return f'  {n}()' if declaration is None else f'  x.{n}()'
def pattern_of(declaration):
    return r"function '(\w+)' does not exist" if declaration is None else r"has no method '(\w+)'"

if os.environ.get('UPDATE_ORACLE') == '1':
    # record which names the Rust compiler accepts (needs YERUX_RUST=target/release/yerux)
    names = set()
    for f in glob.glob('src/check*.rs'):
        names |= set(re.findall(r'"([a-z_][a-z0-9_]*)"', open(f).read()))
    for f in glob.glob('stdlib/prelude*.yx') + glob.glob('stdlib/std/*.yx'):
        names |= set(re.findall(r'\bfn ([a-z_]\w*)', open(f).read()))
    names = sorted(n for n in names if n not in keywords and not n.startswith(('std__', '__')))
    accepted = {}
    for key, declaration in receivers.items():
        unknown = denied(rust, head_of(declaration) + '\n'.join(call_of(declaration, n) for n in names) + '\n}\n', pattern_of(declaration))
        if not unknown:
            sys.exit(f'selfhost names: the Rust compiler rejected no name for {key}: the probe is broken')
        accepted[key] = [n for n in names if n not in unknown]
    json.dump(accepted, open(oracle, 'w'), indent=0, sort_keys=True)
    print('recorded', {k: len(v) for k, v in accepted.items()})
    sys.exit(0)

accepted = json.load(open(oracle))
failures = 0
for key, declaration in receivers.items():
    # one program per name: another name must not pull in the prelude that defines this one
    wrong = [n for n in accepted[key]
             if denied(own, head_of(declaration) + call_of(declaration, n) + '\n}\n', pattern_of(declaration)) and n not in known.get(key, ())]
    print(f'selfhost names: {key}: {len(accepted[key])} names known to Rust, {len(wrong)} denied by the self-host {" ".join(wrong)}')
    failures += len(wrong)
sys.exit(1 if failures else 0)
PY
