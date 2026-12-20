# Shared resource and dex compilation. Callers provide the temporary build directory,
# the resource tree, SDK paths and verified dependencies. Extra Java files are test-only.
compile_android() {
  mkdir -p "$out/classes" "$out/dex"
  sed 's/<manifest /<manifest package="tw.yician.tvremote" /' "$src/AndroidManifest.xml" > "$out/AndroidManifest.xml"
  "$tools/aapt2" compile --dir "$out/res" -o "$out/res.zip"
  "$tools/aapt2" link -I "$jar" --manifest "$out/AndroidManifest.xml" -o "$out/base.apk" --java "$out/java" --min-sdk-version 28 --target-sdk-version 35 --version-code 6 --version-name 1.0 "$out/res.zip"
  find "$src/java" "$out/java" -name '*.java' -print0 | xargs -0 -n 1 printf '"%s"\n' > "$out/sources"
  classpath=$(IFS=:;echo "${deps[*]}")
  javac --release 11 -encoding UTF-8 -cp "$jar:$classpath" -d "$out/classes" @"$out/sources" "$@"
  jar cf "$out/classes.jar" -C "$out/classes" .
  "$tools/d8" --release --lib "$jar" --min-api 28 --output "$out/dex" "$out/classes.jar" "${deps[@]}"
}
