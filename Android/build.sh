#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
sdk=${ANDROID_HOME:?Set ANDROID_HOME}
tools="$sdk/build-tools/${BUILD_TOOLS_VERSION:-36.0.0}"
jar="$sdk/platforms/android-35/android.jar"
source ./dependencies.sh
src=app/src/main
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
mkdir -p build "$out/classes" "$out/res/values" "$out/dex"
cp -R "$src/res/." "$out/res/"
if [[ -n "${REPORT_HOST:-}" && ! "$REPORT_HOST" =~ ^[a-zA-Z0-9.-]+$ ]]; then exit 2; fi
if [[ -n "${REPORT_HOST:-}" ]];then
  printf '<resources><string name="report_endpoint" translatable="false">https://%s/v1/reports</string></resources>\n' "$REPORT_HOST" > "$out/res/values/config.xml"
fi
sed 's/<manifest /<manifest package="tw.yician.tvremote" /' "$src/AndroidManifest.xml" > "$out/AndroidManifest.xml"
"$tools/aapt2" compile --dir "$out/res" -o "$out/res.zip"
"$tools/aapt2" link -I "$jar" --manifest "$out/AndroidManifest.xml" -o "$out/base.apk" --java "$out/java" --min-sdk-version 28 --target-sdk-version 35 --version-code 5 --version-name 1.0 "$out/res.zip"
find "$src/java" "$out/java" -name '*.java' -print0 | xargs -0 -n 1 printf '"%s"\n' > "$out/sources"
classpath=$(IFS=:;echo "${deps[*]}")
javac --release 11 -encoding UTF-8 -cp "$jar:$classpath" -d "$out/classes" @"$out/sources"
jar cf "$out/classes.jar" -C "$out/classes" .
"$tools/d8" --release --lib "$jar" --min-api 28 --output "$out/dex" "$out/classes.jar" "${deps[@]}"
(cd "$out/dex"; zip -q "$out/base.apk" classes.dex)
"$tools/zipalign" -f 4 "$out/base.apk" "$out/aligned.apk"
keys="${TVREMOTE_SIGNING_DIR:-$HOME/.android/tvremote}"
umask 077
mkdir -p "$keys"
if [[ ! -e "$keys/signing.p12" && ! -e "$keys/pass" ]];then
  openssl rand -hex 32 > "$keys/pass"
  keytool -genkeypair -storetype PKCS12 -keystore "$keys/signing.p12" -storepass:file "$keys/pass" -alias tvremote -keyalg RSA -keysize 3072 -validity 10000 -dname 'CN=TVRemote'
fi
"$tools/apksigner" sign --ks "$keys/signing.p12" --ks-pass "file:$keys/pass" --ks-key-alias tvremote --out build/TVRemote.apk "$out/aligned.apk"
"$tools/apksigner" verify --verbose build/TVRemote.apk
echo "APK: $PWD/build/TVRemote.apk"
