# Shared helpers for the selfhost golden tests (sourced; needs ROOT, tmp). The Rust seed is used only to build the stages.
#   SELFHOST_BIN_DIR  directory with the selfhost stages (default: built from the sources into target/golden-stages)
#   UPDATE_GOLDEN=1   rewrite tests/expected/golden/<name>.txt from the selfhost output instead of comparing
export LC_ALL=C
golden_bins() {
  local s
  if [[ -n ${SELFHOST_BIN_DIR:-} ]]; then
    bins=$SELFHOST_BIN_DIR
    for s in "$@"; do [[ -x $bins/$s ]] || { echo "missing selfhost stage $bins/$s" >&2; exit 2; }; done
    return
  fi
  # No directory given: build the stages from this checkout's sources with the Rust seed (cached in target/golden-stages,
  # rebuilt when any selfhost/ or src/ source is newer), so a stale prebuilt target/selfhost can never be compared.
  bins=$ROOT/target/golden-stages
  mkdir -p "$bins"
  local seed=${YERUX_SEED:-} stale
  for s in "$@"; do
    stale=0
    [[ -x $bins/$s ]] || stale=1
    if [[ $stale == 0 && -n $(find "$ROOT/selfhost" "$ROOT/src" -name '*.yx' -newer "$bins/$s" -print -quit) ]]; then stale=1; fi
    [[ $stale == 1 ]] || continue
    if [[ -z $seed ]]; then
      for seed in "$ROOT/target/release/yerux" "$ROOT/target/debug/yerux"; do [[ -x $seed ]] && break; done
      [[ -x $seed ]] || { (cd "$ROOT" && cargo build -q) || exit 2; seed=$ROOT/target/debug/yerux; }
    fi
    "$seed" build "$ROOT/selfhost/$s.yx" -o "$bins/$s" >/dev/null || { echo "cannot build selfhost stage $s with $seed" >&2; exit 2; }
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
