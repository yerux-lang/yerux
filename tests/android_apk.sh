#!/usr/bin/env bash
# tools/android_apk.sh without an emulator: the package has the library stored and aligned for 16 KiB pages, a manifest
# that starts it through NativeActivity, and a valid signature. Needs the Android SDK (ANDROID_HOME); skipped without.
set -uo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
tools=$(ls -d "${ANDROID_HOME:-/nonexistent}"/build-tools/* 2>/dev/null | sort -V | tail -1)
[[ -n $tools ]] && command -v keytool >/dev/null && command -v zip >/dev/null ||
  { echo "android_apk: skipped (no Android SDK)"; exit 0; }
# build tools older than 35 can not align for 16 KiB pages, and those of the SDK run on x86-64 only
{ "$tools/aapt2" version >/dev/null 2>&1 && [[ $(basename "$tools" | cut -d. -f1) -ge 35 ]]; } ||
  { echo "android_apk: skipped (build tools $(basename "$tools") do not serve here)"; exit 0; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fails=0
bad() { echo "FAIL $*"; fails=$((fails+1)); }
export YERUX_ANDROID_KEYSTORE=$tmp/test.keystore
head -c 4096 /dev/zero >"$tmp/lib.so"
if bash tools/android_apk.sh "$tmp/lib.so" "$tmp/app.apk" org.example.check 'A check' >"$tmp/out" 2>&1; then
  "$tools/apksigner" verify "$tmp/app.apk" >/dev/null 2>&1 || bad "signature"
  "$tools/zipalign" -c -P 16 4 "$tmp/app.apk" || bad "alignment"
  unzip -v "$tmp/app.apk" | grep -qE ' Stored .* lib/arm64-v8a/libyerux\.so$' || bad "the library is not stored"
  "$tools/aapt2" dump badging "$tmp/app.apk" >"$tmp/badging" 2>&1
  grep -q "^package: name='org.example.check'" "$tmp/badging" || bad "application id"
  grep -q "launchable-activity: name='android.app.NativeActivity'" "$tmp/badging" || bad "launchable activity"
else
  bad "packaging"; cat "$tmp/out"
fi
bash tools/android_apk.sh "$tmp/lib.so" "$tmp/no.apk" 'bad id' >/dev/null 2>&1 && bad "a bad application id was accepted"
[[ $fails == 0 ]] || { echo "android_apk: $fails failure(s)"; exit 1; }
echo "android_apk: ok"
