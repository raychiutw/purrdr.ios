#!/bin/sh
# 跑 swift test;超過期限還沒結束就印出「還沒結束的測試」與測試程序的堆疊,結束它並以 124 結束(#1468、#1687)。
# - 期限 WATCHDOG_DEADLINE 秒(預設 1380 = 23 分,比步驟的 30 分鐘早,報告才印得完;結束它,後面的步驟才不會被佔住的 .build 拖累)。
# - 期限內結束就原樣傳回 swift test 的結束碼,不吞掉失敗。
# - 測試清單讀測試程序自己即時寫的事件檔。給 swift test 的 --event-stream-output-path 要到整組跑完才產生,
#   即時的那份在 SwiftPM 的暫存位置,路徑從測試程序的啟動參數取得。
# 測試用環境變數:SWIFT_TEST_COMMAND(取代 swift test)。
set -u
here="$(cd "$(dirname "$0")" && pwd)"
deadline="${WATCHDOG_DEADLINE:-1380}"
events="$(mktemp -d)"
trap 'rm -rf "$events"' EXIT

descendants() { # pid:它底下的所有程序(不含自己)
  for child in $(pgrep -P "$1"); do
    echo "$child"
    descendants "$child"
  done
}

report() {
  echo "=== swift test 超過 ${deadline} 秒還沒結束(#1468) ==="
  found=""
  for pid in $(descendants "$runner"); do
    command="$(ps -ww -o command= -p "$pid")"
    case "$command" in *swiftpm-testing-helper*--event-stream-output-path*) ;; *) continue ;; esac
    found=1
    live="$(printf '%s\n' "$command" | sed 's/.*--event-stream-output-path \([^ ]*\).*/\1/')"
    sh "$here/unfinished-tests.sh" "$live"
    if command -v sample > /dev/null; then sample "$pid" 3 2>&1 | sed '/^Binary Images:/,$d'; fi
  done
  [ -n "$found" ] || echo "沒有執行中的測試程序,可能卡在編譯或載入階段"
  echo "=== 以上,結束 swift test ==="
}

${SWIFT_TEST_COMMAND:-swift test} --event-stream-output-path "$events/events.jsonl" --event-stream-version 6.3 "$@" &
runner=$!

stop() { # 結束當下整棵程序樹
  kill -KILL "$runner" $(descendants "$runner") 2> /dev/null
  wait "$runner" 2> /dev/null
}
trap 'stop; exit 130' INT
trap 'stop; exit 143' TERM

waited=0
while kill -0 "$runner" 2> /dev/null; do
  if [ "$waited" -ge "$deadline" ]; then
    report 2>&1
    stop
    exit 124
  fi
  sleep 1
  waited=$((waited + 1))
done
wait "$runner"
