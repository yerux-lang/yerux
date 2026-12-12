# Sourced helper: native_bin prints the compiler the tests use.
#   YERUX_BIN=/path/to/yerux-self  explicit choice
#   default: target/selfhost-native/yerux-self, built from the Rust seed (target/release/yerux) when missing
native_bin() {
  local root=${ROOT:-$PWD} bin=${YERUX_BIN:-}
  if [[ -z $bin ]]; then
    bin=$root/target/selfhost-native/yerux-self
    if [[ ! -x $bin ]]; then
      [[ -x $root/target/release/yerux ]] || { echo "no $bin and no Rust seed: run cargo build --release, or set YERUX_BIN" >&2; return 2; }
      echo "building target/selfhost-native (first run)" >&2
      YERUX_SEED=$root/target/release/yerux bash "$root/selfhost/bootstrap-native.sh" "$root/target/selfhost-native" >/dev/null 2>&1 \
        || { echo "selfhost/bootstrap-native.sh failed" >&2; return 2; }
    fi
  fi
  [[ -x $bin ]] || { echo "not executable: $bin" >&2; return 2; }
  printf '%s\n' "$bin"
}
