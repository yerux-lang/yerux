#!/usr/bin/env bash
# Runs a command against an Android emulator that lives only for it: boots the AVD without a window, runs the command
# with ANDROID_SERIAL set, and shuts the emulator down. One virtual machine at a time on a shared PC: it waits for the
# lock directory ~/yard-machines/vm.lock.d (YERUX_VM_LOCK).
#   tools/android_emu.sh COMMAND [ARGS...]
# Environment: ANDROID_HOME, YERUX_AVD (default yerux-a35).
set -euo pipefail
[[ $# -gt 0 ]] || { echo "usage: $0 COMMAND [ARGS...]" >&2; exit 2; }
sdk=${ANDROID_HOME:?android_emu: set ANDROID_HOME to the Android SDK}
avd=${YERUX_AVD:-yerux-a35}
lock=${YERUX_VM_LOCK:-$HOME/yard-machines/vm.lock.d}
export PATH="$sdk/platform-tools:$PATH" ANDROID_SERIAL=emulator-5580
mkdir -p "$(dirname "$lock")"
until mkdir "$lock" 2>/dev/null; do sleep 20; done
pid=
log=$(mktemp)
cleanup() {
  if [[ -n $pid ]]; then
    adb emu kill >/dev/null 2>&1 || true
    for _ in $(seq 60); do kill -0 "$pid" 2>/dev/null || break; sleep 2; done
    kill "$pid" 2>/dev/null || true
  fi
  rm -f "$log"
  rmdir "$lock"
}
trap cleanup EXIT
"$sdk/emulator/emulator" -avd "$avd" -port 5580 -no-window -no-audio -no-boot-anim -no-snapshot >"$log" 2>&1 &
pid=$!
adb start-server >/dev/null 2>&1
booted=
for _ in $(seq 150); do
  [[ $(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r') == 1 ]] && { booted=1; break; }
  kill -0 "$pid" 2>/dev/null || break
  sleep 4
done
[[ -n $booted ]] || { echo "android_emu: $avd did not boot" >&2; tail -5 "$log" >&2; exit 1; }
"$@"
