#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# -gt 1 || ( $# -eq 1 && $1 != --apk ) ]]; then
  echo "Usage: $0 [--apk]" >&2
  exit 2
fi
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
javac --release 17 -encoding UTF-8 -d "$out" app/src/main/java/tw/yician/tvremote/{Wire,Events,Motion,SamsungSSDP}.java tests/Checks.java
java -ea -cp "$out" tw.yician.tvremote.Checks

if [[ ${1:-} == --apk ]]; then
  # Exercise the full build without touching the release APK, key or report endpoint.
  mkdir -p "$out/check/app"
  cp build.sh compile.sh dependencies.sh "$out/check/"
  cp -R app/src "$out/check/app/"
  REPORT_HOST= TVREMOTE_SIGNING_DIR="$out/keys" "$out/check/build.sh"
  unzip -tq "$out/check/build/TVRemote.apk" classes.dex
fi
