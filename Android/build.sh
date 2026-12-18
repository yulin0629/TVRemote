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
mkdir -p build "$out/res/values"
cp -R "$src/res/." "$out/res/"
if [[ -n "${REPORT_HOST:-}" && ! "$REPORT_HOST" =~ ^[a-zA-Z0-9.-]+$ ]]; then exit 2; fi
if [[ -n "${REPORT_HOST:-}" ]];then
  printf '<resources><string name="report_endpoint" translatable="false">https://%s/v1/reports</string></resources>\n' "$REPORT_HOST" > "$out/res/values/config.xml"
fi
source ./compile.sh
compile_android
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
