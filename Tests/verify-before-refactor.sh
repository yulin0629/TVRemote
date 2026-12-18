#!/usr/bin/env bash
set -euo pipefail

# Refactor gate. This script intentionally exercises the current behavior
# before any production refactor. Keep each stage independently rerunnable.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tvremote-verify.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

run_stage() {
  local name="$1"
  shift
  local log="$tmp/$name.log"
  printf '\n[%s] %s\n' "$name" "$*"
  if "$@" >"$log" 2>&1; then
    tail -n 12 "$log"
    printf '[%s] PASS\n' "$name"
  else
    local code=$?
    cat "$log"
    printf '[%s] FAIL (exit %s)\n' "$name" "$code" >&2
    return "$code"
  fi
}

run_stage git_diff_check git diff --check HEAD
run_stage python_compile python3 -X "pycache_prefix=$tmp/cache" -m compileall -q Tests
run_stage reports node --test Reports/worker.test.mjs
run_stage android_build ./Android/test.sh --apk
run_stage ios_iphone_tests xcodebuild -project TVRemote.xcodeproj -scheme TVRemote \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' \
  -parallel-testing-enabled NO test
run_stage ios_ipad_tests xcodebuild -project TVRemote.xcodeproj -scheme TVRemote \
  -destination 'platform=iOS Simulator,name=iPad (A16),OS=latest' \
  -parallel-testing-enabled NO test
run_stage virtual_tv_faults env PYTHONDONTWRITEBYTECODE=1 python3 Tests/VirtualTV/run.py --verify-faults
run_stage mutation_checks env PYTHONDONTWRITEBYTECODE=1 python3 Tests/mutation.py

printf '\nRefactor gate PASS. No production source was changed by this script.\n'
