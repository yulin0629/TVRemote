#!/bin/bash
# Exercise Android's org.json implementation on a dedicated emulator, without installing an APK.
set -euo pipefail
cd "$(dirname "$0")/.."
serial="${1:?Specify an Android emulator serial}"
[[ "$serial" =~ ^emulator-[0-9]+$ ]] || exit 2
sdk="${ANDROID_HOME:?Set ANDROID_HOME}"
tools="$sdk/build-tools/${BUILD_TOOLS_VERSION:-36.0.0}"
adb="$sdk/platform-tools/adb"
[[ "$("$adb" -s "$serial" shell getprop ro.kernel.qemu)" == 1 ]] || exit 2
source ./dependencies.sh
out="$(mktemp -d)"
remote="/data/local/tmp/tvremote-$(basename "$out").dex"
cleanup() {
  if [[ -n "${pushed:-}" ]]; then "$adb" -s "$serial" shell rm -f "$remote"; fi
  rm -rf "$out"
}
trap cleanup EXIT
mkdir -p "$out/classes" "$out/dex"
jar="$sdk/platforms/android-35/android.jar"
src=app/src/main
sed 's/<manifest /<manifest package="tw.yician.tvremote" /' "$src/AndroidManifest.xml" > "$out/AndroidManifest.xml"
"$tools/aapt2" compile --dir "$src/res" -o "$out/res.zip"
"$tools/aapt2" link -I "$jar" --manifest "$out/AndroidManifest.xml" -o "$out/base.apk" --java "$out/java" --min-sdk-version 28 --target-sdk-version 35 "$out/res.zip"
find "$src/java" "$out/java" -name '*.java' -print0 | xargs -0 -n 1 printf '"%s"\n' > "$out/sources"
classpath=$(IFS=:;echo "${deps[*]}")
javac --release 11 -encoding UTF-8 -cp "$jar:$classpath" -d "$out/classes" @"$out/sources" tests/PlaybackSpeedChecks.java
jar cf "$out/classes.jar" -C "$out/classes" .
"$tools/d8" --release --lib "$jar" --min-api 28 --output "$out/dex" "$out/classes.jar" "${deps[@]}"
"$adb" -s "$serial" push "$out/dex/classes.dex" "$remote"
pushed=yes
"$adb" -s "$serial" shell chmod 0444 "$remote"
"$adb" -s "$serial" shell "CLASSPATH=$remote app_process / tw.yician.tvremote.PlaybackSpeedChecks"
