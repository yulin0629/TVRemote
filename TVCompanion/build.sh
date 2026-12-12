#!/bin/bash
# Personal builds. Keep the signing key outside the checkout to allow in-place updates.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
tools=${BUILD_TOOLS:-${ANDROID_HOME:?}/build-tools/36.0.0}
jar=${ANDROID_JAR:-${ANDROID_HOME:?}/platforms/android-35/android.jar}
keys=${TVREMOTE_SIGNING_DIR:-"$HOME/.local/share/TVRemote/android"}
mkdir -p "$keys" build
if [[ ! -e "$keys/companion.jks" ]]; then
    if [[ ! -e "$keys/password" ]]; then openssl rand -hex 24 > "$keys/password"; fi
    keytool -genkeypair -keystore "$keys/companion.jks" -storepass:file "$keys/password" \
        -alias tvremote -keyalg RSA -keysize 3072 -validity 10000 -dname "CN=TVRemote Local"
fi
temp=$(mktemp -d "$PWD/build/tmp.XXXXXXXX")
mkdir "$temp/classes"
javac --release 8 -encoding UTF-8 -cp "$jar" -d "$temp/classes" src/*.java
jar cf "$temp/classes.jar" -C "$temp/classes" .
"$tools/d8" --lib "$jar" --min-api 26 --output "$temp" "$temp/classes.jar"
"$tools/aapt2" link -I "$jar" --manifest AndroidManifest.xml -o "$temp/package.apk" --min-sdk-version 26 --target-sdk-version 35
(cd "$temp"; zip -q package.apk classes.dex)
"$tools/zipalign" -f 4 "$temp/package.apk" "$temp/align.apk"
"$tools/apksigner" sign --ks "$keys/companion.jks" --ks-pass "file:$keys/password" --ks-key-alias tvremote \
    --out "$temp/signed.apk" "$temp/align.apk"
"$tools/apksigner" verify "$temp/signed.apk"
mv "$temp/signed.apk" build/TVRemote.apk
rm -r "$temp"
