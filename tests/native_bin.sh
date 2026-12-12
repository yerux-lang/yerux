# Sourced helper: native_bin prints the compiler the tests use.
#   YERUX_BIN=/path/to/yerux-self  explicit choice
#   default: target/selfhost-native/yerux-self, built when missing from the signed seed (tools/native_from_seed.sh: no
#   cargo, no cc) or, with YERUX_SEED=/path/to/rust/yerux, from that Rust compiler (selfhost/bootstrap-native.sh)
native_bin() {
  local root=${ROOT:-$PWD} bin=${YERUX_BIN:-}
  if [[ -z $bin ]]; then
    bin=$root/target/selfhost-native/yerux-self
    if [[ ! -x $bin ]]; then
      echo "building target/selfhost-native (first run)" >&2
      if [[ -n ${YERUX_SEED:-} ]]; then
        bash "$root/selfhost/bootstrap-native.sh" "$root/target/selfhost-native" >/dev/null 2>&1 \
          || { echo "selfhost/bootstrap-native.sh failed" >&2; return 2; }
      else
        bash "$root/tools/native_from_seed.sh" "$root/target/selfhost-native" >/dev/null 2>&1 \
          || { echo "tools/native_from_seed.sh failed (run it by hand to see why, or set YERUX_BIN)" >&2; return 2; }
      fi
    fi
  fi
  [[ -x $bin ]] || { echo "not executable: $bin" >&2; return 2; }
  printf '%s\n' "$bin"
}
