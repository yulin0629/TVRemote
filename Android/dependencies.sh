#!/bin/bash
set -euo pipefail
cache="${XDG_CACHE_HOME:-$HOME/.cache}/tvremote-android"
mkdir -p "$cache"
fetch() {
  local resource=$1 hash=$2 file
  file="$cache/${resource##*/}.jar"
  if [[ ! -f "$file" ]]; then
    local tmp
    tmp=$(mktemp "$cache/download.XXXXXXXX")
    curl --fail --silent --show-error --location --proto '=https' --max-time 60 \
      --retry 4 --retry-all-errors --retry-delay 5 \
      "https://repo.maven.apache.org/maven2/$resource.jar" -o "$tmp"
    echo "$hash  $tmp" | shasum -a 256 --check --status
    mv "$tmp" "$file"
  fi
  echo "$hash  $file" | shasum -a 256 --check --status
  deps+=("$file")
}
deps=()
fetch org/java-websocket/Java-WebSocket/1.6.0/Java-WebSocket-1.6.0 eae29213e4f16515639c28957200f011b3967fffcada1962cf0255d24919c22f
fetch org/slf4j/slf4j-api/2.0.17/slf4j-api-2.0.17 7b751d952061954d5abfed7181c1f645d336091b679891591d63329c622eb832
fetch org/slf4j/slf4j-nop/2.0.17/slf4j-nop-2.0.17 3716f83649ec66161a2edefd4f49df34d1dd1c51cdcf941996c6987260f0a829
