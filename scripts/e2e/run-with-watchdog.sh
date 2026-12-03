#!/usr/bin/env bash
# 用法:run-with-watchdog.sh <秒數> <指令...>
# 指令超過時限時，先傾印行程樹、測試行程的堆疊(sample)與 PURRDR_E2E_TRACE 診斷紀錄，再整棵砍掉並以 124 結束。
set -uo pipefail

limit="$1"
shift
trace_file="${PURRDR_E2E_TRACE:-}"

print_trace() {
  if [ -n "$trace_file" ] && [ -f "$trace_file" ]; then
    echo "----- 診斷紀錄 $trace_file -----"
    cat "$trace_file"
  else
    echo "----- 沒有診斷紀錄(測試可能還沒開始跑 RealHostService)-----"
  fi
}

descendants() {
  local child
  for child in $(pgrep -P "$1" 2>/dev/null); do
    echo "$child"
    descendants "$child"
  done
}

# 子行程可能已被收養(孤兒),以名稱再找來 sample(唯讀，不 kill;孤兒由 runner 收尾)。只在 CI 上做。
orphans_by_name() {
  if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
    pgrep -f 'swiftpm-testing|xctest|purrdr-host-service|fake-herdr' 2>/dev/null
  fi
}

dump_state() {
  local root_pid="$1" pid
  echo "::group::看門狗:行程樹"
  ps -axo pid,ppid,pgid,stat,etime,time,command | awk -v root="$root_pid" 'NR == 1 || $1 == root' || true
  for pid in $(descendants "$root_pid"); do
    ps -o pid,ppid,pgid,stat,etime,time,command -p "$pid" | tail -n +2 || true
  done
  echo "::endgroup::"
  for pid in $( (descendants "$root_pid"; orphans_by_name) | sort -u); do
    [ "$pid" = "$$" ] && continue
    echo "::group::看門狗:sample pid $pid($(ps -o comm= -p "$pid" 2>/dev/null))"
    sample "$pid" 3 2>&1 | head -n 400 || true
    echo "::endgroup::"
  done
  print_trace
}

"$@" &
command_pid=$!
started=$SECONDS
while kill -0 "$command_pid" 2>/dev/null; do
  if (( SECONDS - started >= limit )); then
    echo "::error::看門狗:${limit} 秒內沒結束，傾印狀態後終止"
    dump_state "$command_pid"
    for pid in $(descendants "$command_pid") "$command_pid"; do
      kill -KILL "$pid" 2>/dev/null || true
    done
    exit 124
  fi
  sleep 2
done
wait "$command_pid"
status=$?
echo "::group::診斷紀錄(結束碼 $status)"
print_trace
echo "::endgroup::"
exit "$status"
