#!/usr/bin/env bash
set -euo pipefail

# Verification ladder for TVRemote. Keep the fast path short and leave the
# expensive mutation/fault suite behind the explicit refactor tier.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

usage() {
  cat <<'EOF'
用法：Tests/verify.sh quick|candidate|refactor

quick      日常改動，跑靜態檢查、回報服務、Android 主機測試、iPhone 和 Watch 測試
candidate  TestFlight 候選，另跑 iPad 和虛擬電視正常流程
refactor   重構前後完整門檻，包含故障注入與變異測試

可用環境變數：
  TVREMOTE_IOS_DEVICE    預設 iPhone 17
  TVREMOTE_IPAD_DEVICE   預設 iPad (A16)
  TVREMOTE_WATCH_DEVICE  預設 Apple Watch SE 3 (40mm)
EOF
}

mode="${1:-}"
case "$mode" in
  quick|candidate|refactor) ;;
  -h|--help|"") usage; exit "$([[ "$mode" == "" ]] && echo 2 || echo 0)" ;;
  *) usage >&2; exit 2 ;;
esac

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

ios_test() {
  local name="$1"
  run_stage "$name" xcodebuild -project TVRemote.xcodeproj -scheme TVRemote \
    -destination "platform=iOS Simulator,name=$2,OS=latest" \
    -parallel-testing-enabled NO test
}

watch_test() {
  run_stage watch_tests xcodebuild -project TVRemote.xcodeproj -scheme TVRemoteWatch \
    -destination "platform=watchOS Simulator,name=$TVREMOTE_WATCH_DEVICE,OS=latest" \
    -parallel-testing-enabled NO test
}

run_stage git_diff_check git diff --check HEAD
run_stage python_compile python3 -X "pycache_prefix=$tmp/cache" -m compileall -q Tests
run_stage localizations python3 Tests/check-localizations.py
run_stage reports node --test Reports/worker.test.mjs
TVREMOTE_IOS_DEVICE="${TVREMOTE_IOS_DEVICE:-iPhone 17}"
TVREMOTE_IPAD_DEVICE="${TVREMOTE_IPAD_DEVICE:-iPad (A16)}"
TVREMOTE_WATCH_DEVICE="${TVREMOTE_WATCH_DEVICE:-Apple Watch SE 3 (40mm)}"
run_stage android_host ./Android/test.sh
ios_test ios_iphone_tests "$TVREMOTE_IOS_DEVICE"
watch_test

if [[ "$mode" == candidate ]]; then
  ios_test ios_ipad_tests "$TVREMOTE_IPAD_DEVICE"
  run_stage virtual_tv_baseline env PYTHONDONTWRITEBYTECODE=1 python3 Tests/VirtualTV/run.py
elif [[ "$mode" == refactor ]]; then
  run_stage full_refactor_gate Tests/verify-before-refactor.sh
fi

printf '\nTVRemote %s verification PASS.\n' "$mode"
