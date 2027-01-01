#!/usr/bin/env bash
# Starts a package built from tests/android/window.yx on the running device and reads the screen.
#   tools/android_emu.sh tools/android_window.sh APP.apk [APPLICATION_ID]
set -euo pipefail
apk=${1:?usage: android_window.sh APP.apk [APPLICATION_ID]}
id=${2:-dev.yerux.app}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
adb install -r "$apk" >/dev/null
adb logcat -c
adb shell am start -W -n "$id/android.app.NativeActivity" | grep -E '^Status:'
sleep 5
# the raw capture: width, height, format and colour space of 32 bits, then RGBA pixels
pixel() { # file x y
  python3 -I -c 'import struct,sys
d=open(sys.argv[1],"rb").read(); w=struct.unpack_from("<I",d)[0]; at=16+4*(int(sys.argv[3])*w+int(sys.argv[2]))
print("%d,%d,%d" % tuple(d[at:at+3]))' "$@"
}
fails=0
expect() { # name got want
  if [[ $2 == "$3" ]]; then echo "ok   $1 $2"; else echo "FAIL $1: $2, expected $3"; fails=$((fails+1)); fi
}
adb exec-out screencap >"$tmp/first"
size=$(adb shell wm size | tr -d '\r' | awk '{print $NF}')
width=${size%x*} height=${size#*x}
expect background "$(pixel "$tmp/first" 20 $((height / 4)))" 0,64,128
expect square "$(pixel "$tmp/first" $((width / 2)) $((height / 2)))" 255,255,255
adb logcat -d -s yerux:* DEBUG:* AndroidRuntime:E | grep -v '^-' | cut -c30- || true
adb uninstall "$id" >/dev/null
[[ $fails == 0 ]] || { echo "android_window: $fails failure(s)"; exit 1; }
echo "android_window: ok"
