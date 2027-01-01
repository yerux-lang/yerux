#!/usr/bin/env bash
# Packages an arm64 shared library as an installable application (docs/DESIGN-ANDROID.md). The system starts it with
# its own NativeActivity, which loads the library and calls ANativeActivity_onCreate: no Java is involved.
#   tools/android_apk.sh LIBRARY.so OUT.apk [APPLICATION_ID [LABEL]]
# Environment: ANDROID_HOME (the SDK: a platform and build tools), YERUX_ANDROID_KEYSTORE, YERUX_ANDROID_KEYPASS
# (default: ~/.android/debug.keystore and its usual password; a debug key is made there when missing).
set -euo pipefail
if [[ $# -lt 2 || $# -gt 4 ]]; then
  echo "usage: $0 LIBRARY.so OUT.apk [APPLICATION_ID [LABEL]]" >&2
  exit 2
fi
library=$1
out=$(realpath -m -- "$2")
id=${3:-dev.yerux.app}
label=${4:-Yerux}
[[ -f $library ]] || { echo "android_apk: no library $library" >&2; exit 2; }
[[ $id =~ ^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$ ]] || { echo "android_apk: bad application id $id" >&2; exit 2; }
[[ $label =~ ^[A-Za-z0-9\ ._-]+$ ]] || { echo "android_apk: the label takes letters, digits, space, . _ -" >&2; exit 2; }
sdk=${ANDROID_HOME:?android_apk: set ANDROID_HOME to the Android SDK}
newest() { ls -d "$1"/* 2>/dev/null | sort -V | tail -1; }
tools=$(newest "$sdk/build-tools")
platform=$(newest "$sdk/platforms")
[[ -x $tools/aapt2 && -f $platform/android.jar ]] || { echo "android_apk: no build tools or platform in $sdk" >&2; exit 2; }
key=${YERUX_ANDROID_KEYSTORE:-$HOME/.android/debug.keystore}
pass=${YERUX_ANDROID_KEYPASS:-android}
if [[ ! -f $key ]]; then
  mkdir -p "$(dirname "$key")"
  keytool -genkeypair -keystore "$key" -storepass "$pass" -keypass "$pass" -alias androiddebugkey \
    -keyalg RSA -keysize 2048 -validity 10000 -dname 'CN=Android Debug,O=Android,C=US' >/dev/null 2>&1
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# dark icons in the system bars, for the light window of a program
mkdir -p "$work/res/values"
cat >"$work/res/values/styles.xml" <<XML
<resources>
  <style name="Yerux" parent="@android:style/Theme.DeviceDefault.Light.NoActionBar">
    <item name="android:windowLightStatusBar">true</item>
    <item name="android:windowLightNavigationBar">true</item>
  </style>
</resources>
XML
cat >"$work/AndroidManifest.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="$id" android:versionCode="1" android:versionName="1.0">
  <uses-sdk android:minSdkVersion="29" android:targetSdkVersion="35"/>
  <application android:label="$label" android:theme="@style/Yerux" android:hasCode="false" android:extractNativeLibs="false" android:debuggable="true">
    <activity android:name="android.app.NativeActivity" android:exported="true" android:configChanges="orientation|screenSize|smallestScreenSize|screenLayout|keyboard|keyboardHidden|navigation|uiMode|density">
      <meta-data android:name="android.app.lib_name" android:value="yerux"/>
      <intent-filter>
        <action android:name="android.intent.action.MAIN"/>
        <category android:name="android.intent.category.LAUNCHER"/>
      </intent-filter>
    </activity>
  </application>
</manifest>
XML
"$tools/aapt2" compile --dir "$work/res" -o "$work/res.zip"
# the newest platform these build tools can read: an SDK may hold one newer than they are
linked=
while read -r jar; do
  "$tools/aapt2" link -o "$work/base.apk" --manifest "$work/AndroidManifest.xml" -I "$jar" "$work/res.zip" \
    2>"$work/aapt2.log" && { linked=1; break; }
done < <(ls "$sdk"/platforms/*/android.jar | sort -rV)
[[ -n $linked ]] || { cat "$work/aapt2.log" >&2; exit 1; }
mkdir -p "$work/lib/arm64-v8a"
cp -- "$library" "$work/lib/arm64-v8a/libyerux.so"
# stored, not compressed: the system maps the library straight out of the package
(cd "$work" && zip -q -0 base.apk lib/arm64-v8a/libyerux.so)
"$tools/zipalign" -f -P 16 4 "$work/base.apk" "$work/aligned.apk"
"$tools/apksigner" sign --ks "$key" --ks-pass "pass:$pass" --key-pass "pass:$pass" --out "$out" "$work/aligned.apk"
rm -f "$out.idsig"
echo "android_apk: $out ($id)"
