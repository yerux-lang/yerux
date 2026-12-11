# Shared helpers for the selfhost golden tests (sourced; needs ROOT, tmp). No cargo, no Rust binary.
#   SELFHOST_BIN_DIR  directory with the selfhost stages (default target/selfhost)
#   UPDATE_GOLDEN=1   rewrite tests/expected/golden/<name>.txt from the selfhost output instead of comparing
export LC_ALL=C
golden_bins() {
  bins=${SELFHOST_BIN_DIR:-$ROOT/target/selfhost}
  local s
  for s in "$@"; do
    [[ -x $bins/$s ]] || { echo "missing selfhost stage $bins/$s: run selfhost/bootstrap-native.sh (or set SELFHOST_BIN_DIR)" >&2; exit 2; }
  done
}
# golden_check <name> <actual-file>: compare with (or update) tests/expected/golden/<name>.txt
golden_check() {
  local want="$ROOT/tests/expected/golden/$1.txt"
  if [[ ${UPDATE_GOLDEN:-0} == 1 ]]; then cp "$2" "$want"; echo "golden updated: $want"; return 0; fi
  [[ -f $want ]] || { echo "missing golden $want (UPDATE_GOLDEN=1 to create)" >&2; return 1; }
  diff -u "$want" "$2" | cut -c1-200 | head -n 40 >&2
  cmp -s "$want" "$2"
}
yx_files() { git -C "$ROOT" ls-files -- '*.yx' | sort; }
