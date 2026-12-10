#!/usr/bin/env bash
# The self-hosted checker lists the built-in methods and functions by hand. This asks both compilers about every name
# the Rust checker and the library mention, and fails when the self-hosted one denies a name the Rust one knows.
#
#   tests/selfhost_names.sh        YERUX_RUST selects the compiler; SELFHOST_BIN_DIR holds the built stages
set -uo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C.UTF-8
export YERUX_RUST=${YERUX_RUST:-$PWD/target/release/yerux}
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
ulimit -s 262144 2>/dev/null || true
bins=${SELFHOST_BIN_DIR:-$PWD/target/selfhost}
if [[ ! -x $bins/yerux-self ]]; then
  [[ -z ${SELFHOST_BIN_DIR:-} ]] || { echo "selfhost names: no stages in $bins" >&2; exit 2; }
  # a checkout that has not bootstrapped (run_all.sh on a fresh clone) builds its own
  [[ -x $YERUX_RUST ]] || { cargo build -q && YERUX_RUST=$PWD/target/debug/yerux; }
  bins=$tmp/stages
  source selfhost/bootstrap.sh
  YERUX_SEED=$YERUX_RUST seed_selfhost "$bins" || exit 2
else
  mkdir -p "$tmp/stages"
  cp -a "$bins"/{lexer,parser,resolve,types,codegen,fmt,yerux-self} "$tmp/stages/" || exit 2
  bins=$tmp/stages
  source selfhost/bootstrap.sh
fi
# the names come with the preludes, read from beside the driver: take them from this checkout, as a bootstrap's copy
# may be missing or older
set +e
prepare_selfhost_runtime "$bins" || exit 2
if ! diff <(bash selfhost/gen_names.sh) selfhost/check/names.yx >&2; then
  echo "selfhost names: selfhost/check/names.yx is stale: run selfhost/gen_names.sh >selfhost/check/names.yx" >&2
  exit 1
fi
python3 -I - "$YERUX_RUST" "$bins/yerux-self" "$tmp" <<'PY'
import glob, re, subprocess, sys
rust, own, tmp = sys.argv[1:4]
keywords = set('fn let var if else while for in return break continue match struct enum trait impl import pub true false view mut move self Self spawn defer unsafe const type extern derive as dyn where test comptime parallel scope owned main _'.split())
names = set()
for f in glob.glob('src/check*.rs'):
    names |= set(re.findall(r'"([a-z_][a-z0-9_]*)"', open(f).read()))
for f in glob.glob('src/prelude*.yx') + glob.glob('src/std/*.yx'):
    names |= set(re.findall(r'\bfn ([a-z_]\w*)', open(f).read()))
names = sorted(n for n in names if n not in keywords and not n.startswith(('std__', '__')))
# called with no prelude in sight: only an invalid program does that
known = {'free': set('mutex_update mutex_with mutex_with_view ok_or rwlock_read rwlock_write'.split())}
receivers = {'String': 'var x = String.from("a")', 'List<Int>': 'var x = List<Int>.new()',
             'List<String>': 'var x = List<String>.new()', 'free': None}

def denied(compiler, source, pattern):
    path = tmp + '/probe.yx'
    open(path, 'w').write(source)
    run = subprocess.run([compiler, 'check', path], capture_output=True, text=True, timeout=300)
    return set(re.findall(pattern, run.stdout + run.stderr))

failures = 0
for key, declaration in receivers.items():
    pattern = r"function '(\w+)' does not exist" if declaration is None else r"has no method '(\w+)'"
    def call(n):
        return f'  {n}()' if declaration is None else f'  x.{n}()'
    head = 'fn main() {\n' + ('' if declaration is None else f'  {declaration}\n')
    unknown = denied(rust, head + '\n'.join(call(n) for n in names) + '\n}\n', pattern)
    if not unknown:
        sys.exit(f'selfhost names: the Rust compiler rejected no name for {key}: the probe is broken')
    # one program per name: another name must not pull in the prelude that defines this one
    accepted = [n for n in names if n not in unknown]
    wrong = [n for n in accepted if denied(own, head + call(n) + '\n}\n', pattern) and n not in known.get(key, ())]
    print(f'selfhost names: {key}: {len(accepted)} names known to Rust, {len(wrong)} denied by the self-host {" ".join(wrong)}')
    failures += len(wrong)
sys.exit(1 if failures else 0)
PY
