#!/bin/bash
# Exercise receiver state and Android org.json on a dedicated emulator, without installing an APK.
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
mkdir -p "$out/res"
jar="$sdk/platforms/android-35/android.jar"
src=app/src/main
cp -R "$src/res/." "$out/res/"
source ./compile.sh
compile_android tests/PlaybackSpeedChecks.java
"$adb" -s "$serial" push "$out/dex/classes.dex" "$remote"
pushed=yes
"$adb" -s "$serial" shell chmod 0444 "$remote"
"$adb" -s "$serial" shell "CLASSPATH=$remote app_process / tw.yician.tvremote.PlaybackSpeedChecks"
