# Linux on AArch64: where the native backend differs from the x86-64 one (docs/KNOWN-ISSUES.md). Sourced by the tests.
arm_linux() { [ "$(uname -sm)" = 'Linux aarch64' ]; }
# arm_same_panic <want> <got>: the AArch64 Linux backend prints a failed index without ": index N, length M" and an
# explicit panic (panic, unwrap, expect...) without its "  at file:line:col" line. Nothing else may differ: the
# detail is dropped from the expected text and the only lines allowed to be missing are position lines.
arm_same_panic() {
  local d
  d=$(diff <(sed -E 's/(panic: index out of range): index -?[0-9]+, length [0-9]+$/\1/' "$1") "$2") && return 0
  ! grep -qvE '^(<   at |[0-9,]+d[0-9]+$)' <<<"$d"
}
# same_output <want> <got>: byte equality, except for the two gaps above on Linux AArch64.
same_output() {
  cmp -s "$1" "$2" && return 0
  arm_linux && arm_same_panic "$1" "$2"
}
