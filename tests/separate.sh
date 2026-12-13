#!/usr/bin/env bash
# Separate compilation on the native selfhost driver (docs/MODULE_OBJECT.md): `obj build` makes one object per module,
# the program links them with --obj, and the result equals the one-unit build. No C backend, no cc.
# usage: tests/separate.sh [DRIVER]   (the C-cache `--separate` flow is tests/separate_c.sh)
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT" || exit 2
Y="$(realpath "${1:-${Y:-$ROOT/target/selfhost-native/yerux-self}}")"
export YERUX_CC=/no/existe
T="$(mktemp -d /tmp/yerux_sep.XXXXXX)"; trap 'rm -rf "$T"' EXIT
fails=0
note() { echo "FAIL: $*"; fails=$((fails+1)); }
cp tests/modobj/geom.yx tests/modobj/util.yx tests/modobj/app.yx "$T/"
objs() { "$Y" obj build "$T/geom.yx" -o "$T/geom.yxo" >/dev/null && "$Y" obj build "$T/util.yx" -o "$T/util.yxo" >/dev/null; }
link() { "$Y" build "$T/app.yx" --obj "$T/geom.yxo" --obj "$T/util.yxo" -o "$T/app" >/dev/null 2>"$T/err" || { note "link: $(head -n 2 "$T/err")"; return 1; }; }
objs || note "obj build"
link; [ "$("$T/app")" = 42 ] || note "first run"
"$Y" obj info "$T/geom.yxo" >/dev/null 2>&1 || note "obj info"
"$Y" obj check "$T/geom.yxo" >/dev/null 2>&1 || note "obj check"
# body of one module changes: its object is rebuilt, the program links again
sed -i 's/return x + x/return 2 * x/' "$T/util.yx"
objs; link; [ "$("$T/app")" = 42 ] || note "run after util change"
# only main changes: the objects are reused as they are
sed -i 's/geom.area(6, 7)/geom.area(7, 7)/' "$T/app.yx"
link; [ "$("$T/app")" = 49 ] || note "run after main change: $("$T/app")"
# the linked build and the one-unit build agree
"$Y" build "$T/app.yx" -o "$T/app1" >/dev/null 2>&1
[ "$("$T/app")" = "$("$T/app1")" ] || note "linked and single-unit builds differ"
# programs with generated helpers (drop glue, dyn tables) build natively and match their goldens
"$Y" build tests/drop_basic.yx -o "$T/d" >/dev/null 2>&1 && "$T/d" | diff -q - tests/expected/drop_basic.out >/dev/null || note "drop_basic"
"$Y" build tests/dyn_shapes.yx -o "$T/d2" >/dev/null 2>&1 && "$T/d2" | diff -q - tests/expected/dyn_shapes.out >/dev/null || note "dyn_shapes"
[ $fails = 0 ] && echo "separate: ok" || echo "separate: $fails failure(s)"
exit $fails
