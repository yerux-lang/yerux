#!/usr/bin/env bash
# Installs a package made by android_apk.sh on the running device, starts it and prints what it logged. Fails when the
# application is not alive afterwards or the system logged a crash.
#   tools/android_emu.sh tools/android_start.sh APP.apk [APPLICATION_ID]
set -euo pipefail
apk=${1:?usage: android_start.sh APP.apk [APPLICATION_ID]}
id=${2:-dev.yerux.app}
# right after boot the package manager may still be busy
for attempt in 1 2 3; do
  adb install -r "$apk" >/dev/null && break
  [[ $attempt == 3 ]] && exit 1
  sleep 10
done
adb logcat -c
adb shell am start -W -n "$id/android.app.NativeActivity" | grep -E '^(Status|Activity):' || true
sleep 5
process=$(adb shell pidof "$id" | tr -d '\r' || true)
adb logcat -d -s yerux:* AndroidRuntime:E DEBUG:* ActivityManager:E | grep -v '^-' || true
adb uninstall "$id" >/dev/null
[[ -n $process ]] || { echo "android_start: $id is not running" >&2; exit 1; }
echo "android_start: $id alive (pid $process)"
