#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
javac --release 17 -encoding UTF-8 -d "$out" app/src/main/java/tw/yician/tvremote/{Wire,Events,Motion}.java tests/Checks.java
java -ea -cp "$out" tw.yician.tvremote.Checks
