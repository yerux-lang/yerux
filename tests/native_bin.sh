# Sourced helper: native_bin prints the compiler the tests use.
#   YERUX_BIN=/path/to/yerux-self  explicit choice (a warning when it is older than the compiler sources)
#   default: target/selfhost-native/yerux-self, built from the signed seed (tools/native_from_seed.sh: no external
#   compiler, no system compiler) when missing, and rebuilt when a source of the compiler is newer than it.
#   YERUX_CI_PREBUILT=1 or YERUX_NO_REBUILD=1: never rebuild, fail instead.
# native_check makes these checks; it exports YERUX_NATIVE_CHECKED so that the scripts started afterwards do not
# rebuild the compiler under each other's feet.

# The first source of the compiler that is newer than the binary $2 of the checkout $1; nothing when it is up to date.
native_newer_source() {
  local root=$1 bin=$2 found
  # in selfhost/ only the sources and the seed pin; every file of the other two is built in or installed
  found=$(find "$root/selfhost" -type f \( -name '*.yx' -o -name '*.sh' -o -name seed.pin \) -newer "$bin" -print -quit 2>/dev/null)
  [[ -n $found ]] || found=$(find "$root/stdlib" "$root/data/project-templates" -type f -newer "$bin" -print -quit 2>/dev/null)
  [[ -n $found ]] || { [[ $root/VERSION -nt $bin ]] && found=$root/VERSION; }
  [[ -z $found ]] || printf '%s\n' "$found"
}

native_build() {
  bash "$1/tools/native_from_seed.sh" "$1/target/selfhost-native" >/dev/null 2>&1 \
    || { echo "tools/native_from_seed.sh failed (run it by hand to see why, or set YERUX_BIN)" >&2; return 2; }
}

native_check() {
  [[ -z ${YERUX_NATIVE_CHECKED:-} ]] || return 0
  local root=${ROOT:-$PWD} bin=${YERUX_BIN:-} newer
  local own=$root/target/selfhost-native/yerux-self
  if [[ -n $bin && ! $bin -ef $own ]]; then
    newer=$(native_newer_source "$root" "$bin")
    [[ -z $newer || ! -e $bin ]] \
      || echo "warning: YERUX_BIN=$bin is older than ${newer#"$root"/}: it may not be what these sources build" >&2
  fi
  # the default binary: some scripts use it even when YERUX_BIN names another one
  if [[ ! -x $own ]]; then
    if [[ -z $bin ]]; then
      echo "building target/selfhost-native (first run)" >&2
      native_build "$root" || return 2
    fi
  else
    newer=$(native_newer_source "$root" "$own")
    if [[ -n $newer ]]; then
      if [[ ${YERUX_CI_PREBUILT:-0} == 1 || ${YERUX_NO_REBUILD:-0} == 1 ]]; then
        echo "target/selfhost-native is older than ${newer#"$root"/} and rebuilding is off (YERUX_CI_PREBUILT / YERUX_NO_REBUILD): run tools/native_from_seed.sh target/selfhost-native" >&2
        return 2
      fi
      echo "rebuilding target/selfhost-native: ${newer#"$root"/} is newer than the binary" >&2
      (
        # one rebuild at a time; whoever waited finds it done
        if command -v flock >/dev/null 2>&1; then flock 8; fi
        [[ -x $own && -z $(native_newer_source "$root" "$own") ]] || native_build "$root"
      ) 8>"$root/target/.selfhost-native.lock" || return 2
    fi
  fi
  export YERUX_NATIVE_CHECKED=1
}

native_bin() {
  local root=${ROOT:-$PWD} bin=${YERUX_BIN:-}
  native_check || return 2
  [[ -n $bin ]] || bin=$root/target/selfhost-native/yerux-self
  [[ -x $bin ]] || { echo "not executable: $bin" >&2; return 2; }
  printf '%s\n' "$bin"
}
