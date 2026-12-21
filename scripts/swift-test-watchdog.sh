#!/bin/sh
# 跑 swift test,並在步驟卡太久時印出「還沒結束的測試」(#1468;卡死由 CI 的 timeout-minutes 擋,這裡只負責定位)。
# - 輸出照常即時透出,同時存一份給 scripts/unfinished-tests.sh 判讀。
# - 超過 WATCHDOG_DEADLINE 秒(預設 1380 = 23 分,比 package job 的 30 分鐘早)還沒結束,
#   就印一次報告,之後每 WATCHDOG_INTERVAL 秒(預設 120)再印,直到結束;不終止 swift test。
# - 結束碼原樣傳回 swift test 的,不吞掉失敗。
# 測試用環境變數:SWIFT_TEST_COMMAND(取代 swift test)。
set -u
here="$(cd "$(dirname "$0")" && pwd)"
deadline="${WATCHDOG_DEADLINE:-1380}"
interval="${WATCHDOG_INTERVAL:-120}"
log="$(mktemp)"
done_flag="$log.done"
rcfile="$log.rc"
trap 'rm -f "$log" "$done_flag" "$rcfile"' EXIT

(
  ${SWIFT_TEST_COMMAND:-swift test} "$@" 2>&1
  echo $? > "$rcfile"
  : > "$done_flag"
) | tee "$log" &
runner=$!

(
  # deadline 以 sleep 1 計秒,swift test 結束就停。
  waited=0
  while [ "$waited" -lt "$deadline" ]; do
    [ -e "$done_flag" ] && exit 0
    sleep 1; waited=$((waited + 1))
  done
  while [ ! -e "$done_flag" ]; do
    {
      echo "=== swift test 已超過 ${deadline} 秒還沒結束(#1468) ==="
      report="$(sh "$here/unfinished-tests.sh" "$log")"
      if [ -n "$report" ]; then echo "$report"; else echo "尚未結束的測試:(輸出裡沒有已開始未結束的測試,可能卡在編譯或載入階段)"; fi
      echo "=== 以上 ==="
    } 2>&1
    s=0
    while [ "$s" -lt "$interval" ] && [ ! -e "$done_flag" ]; do sleep 1; s=$((s + 1)); done
  done
) &
watcher=$!

wait "$runner"
: > "$done_flag"
wait "$watcher" 2>/dev/null
rc=1
[ -f "$rcfile" ] && rc="$(cat "$rcfile")"
exit "$rc"
