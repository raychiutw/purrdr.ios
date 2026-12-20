#!/usr/bin/env bash
# 匯出 archive(xcodebuild -exportArchive),向 Apple 連線逾時就重試(#1371、#1372;beta 與正式 workflow 共用)。
# 用法:scripts/export-with-retry.sh <check|upload> <xcodebuild -exportArchive 的參數…>
#   check :上傳前的簽章檢查匯出(destination export)
#   upload:正式上傳;Apple 回「重複上傳」視為已送達(重跑時前一次其實已上傳成功)
# 只有連線類錯誤才重試,最多 3 次,間隔 60、120 秒;其他錯誤立刻以 xcodebuild 的結束碼失敗。
# 測試用:XCODEBUILD、SLEEP 換成假的執行檔(scripts/tests/export-with-retry-test.sh)。
set -euo pipefail

mode="${1:-}"
case "$mode" in
  check|upload) shift ;;
  *) echo "::error::export-with-retry.sh 的模式要是 check 或 upload(收到「$mode」)" >&2; exit 2 ;;
esac

xcodebuild="${XCODEBUILD:-xcodebuild}"
sleep_cmd="${SLEEP:-sleep}"
log="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/export-attempt.log"
attempt=1
while :; do
  # if 條件內的失敗不會觸發 errexit,不必關掉 set -e;失敗時取 xcodebuild 自己的結束碼。
  if "$xcodebuild" -exportArchive "$@" 2>&1 | tee "$log"; then status=0; else status=${PIPESTATUS[0]}; fi
  if [ "$status" -eq 0 ]; then exit 0; fi
  if [ "$mode" = upload ] && grep -qiE 'ITMS-90189|redundant binary upload|already uploaded a build' "$log"; then
    echo "::warning::Apple 已經收到這個 build(重複上傳),直接等 TestFlight 可測試"
    exit 0
  fi
  if [ "$attempt" -ge 3 ]; then
    exit "$status"
  fi
  if ! grep -qiE 'timed out|network connection was lost|could not connect|internet connection appears to be offline|service unavailable|temporarily unavailable|connection reset|connection refused' "$log"; then
    exit "$status"
  fi
  delay=$((attempt * 60))
  echo "::warning::exportArchive 連線逾時(第 $attempt 次),$delay 秒後重試"
  "$sleep_cmd" "$delay"
  attempt=$((attempt + 1))
done
