#!/bin/sh
# scripts/unfinished-tests.sh 與 scripts/swift-test-watchdog.sh 的測試(#1468、#1687)。
# fixture 是真實 swift test 執行到一半時,測試程序的事件檔(流量守門還在跑,其餘已結束;去掉本機路徑與顯示文字)。
# 卡死的情境用假的 swift test 演出,不靠真實等待。
set -eu
cd "$(dirname "$0")/../.."
. scripts/tests/mutation-helper.sh
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail=0
bad() { echo "FAIL: $1"; fail=1; }
running=scripts/tests/fixtures/swift-test-events-running.jsonl
hung='HTTPS:一小時(閒置、工作各半，列表與聊天同時可見)的請求數與估算位元組在上限內'
hung_id='PurrdrCoreTests.TrafficGuardTests/httpsHourStaysWithinBudget()/TrafficGuardTests.swift:88:6'

event() { printf '{"kind":"event","payload":{"kind":"%s","testID":"%s"},"version":"6.3.0"}\n' "$1" "$2"; }
{ cat "$running"; event testEnded "$hung_id"; event testEnded PurrdrCoreTests.TrafficGuardTests; } > "$work/finished.jsonl"
{ cat "$running"; event testSkipped "$hung_id"; event testEnded PurrdrCoreTests.TrafficGuardTests; } > "$work/skipped.jsonl"
{ cat "$running"; printf '{"kind":"event","payl'; } > "$work/cut.jsonl"

# 名單的規則;mutation 也跑同一份。
check_list() { # 腳本
  # 1. 只列真正沒結束的那一條,帶名稱與位置;已結束的不列。
  out="$(sh "$1" "$running")" || return 1
  echo "$out" | grep -qF "$hung" || return 1
  echo "$out" | grep -qF 'PurrdrCoreTests/TrafficGuardTests.swift:88' || return 1
  [ "$(echo "$out" | grep -c '^  測試 ')" -eq 1 ] || return 1
  [ "$(echo "$out" | grep -c '^  Suite ')" -eq 1 ] || return 1
  # 2. 補上結束事件就什麼都不印。
  out="$(sh "$1" "$work/finished.jsonl")" && [ -z "$out" ] || return 1
  # 3. 略過的測試不算沒結束。
  out="$(sh "$1" "$work/skipped.jsonl")" && [ -z "$out" ] || return 1
  # 4. 最後一行只寫到一半:前面的照樣判讀。
  sh "$1" "$work/cut.jsonl" | grep -qF "$hung" || return 1
}
check_list scripts/unfinished-tests.sh || bad "未結束名單不符"

# 5. watchdog:結束碼原樣傳回,輸出原樣透出,通過時不印卡死報告。
mkdir "$work/bin"
cat > "$work/fake-pass" <<'F'
#!/bin/sh
echo "測試輸出"; exit 0
F
cat > "$work/fake-fail" <<'F'
#!/bin/sh
echo "測試輸出"; exit 7
F
# 假的 swift test:像 SwiftPM 一樣把即時事件檔的路徑交給測試程序,然後一直不結束。
cat > "$work/fake-hang" <<'F'
#!/bin/sh
"$FAKE_BIN/swiftpm-testing-helper" --test-bundle-path X --event-stream-version 6.3 --event-stream-output-path "$FAKE_EVENTS" X --testing-library swift-testing &
echo $! > "$FAKE_BIN/helper.pid"
wait
F
# 讀一個沒人寫的 FIFO:一直等,不用計時。
cat > "$work/bin/swiftpm-testing-helper" <<'F'
#!/bin/sh
exec 3<> "$FAKE_BIN/never"; read -r _ <&3
F
# 還沒跑到測試(例如卡在編譯):沒有測試程序。
cp "$work/bin/swiftpm-testing-helper" "$work/fake-build-hang"
mkfifo "$work/bin/never"
chmod +x "$work"/fake-* "$work/bin/swiftpm-testing-helper"
export FAKE_BIN="$work/bin" FAKE_EVENTS="$PWD/$running"

rc=0; WATCHDOG_DEADLINE=3600 SWIFT_TEST_COMMAND="$work/fake-pass" sh scripts/swift-test-watchdog.sh > "$work/pass.out" 2>&1 || rc=$?
[ "$rc" -eq 0 ] || bad "swift test 成功時 watchdog 結束碼應為 0(是 $rc)"
grep -qF '測試輸出' "$work/pass.out" || bad "watchdog 沒透出 swift test 輸出"
grep -qF '還沒結束' "$work/pass.out" && bad "正常通過不該印卡死報告"
rc=0; WATCHDOG_DEADLINE=3600 SWIFT_TEST_COMMAND="$work/fake-fail" sh scripts/swift-test-watchdog.sh > "$work/fail.out" 2>&1 || rc=$?
[ "$rc" -eq 7 ] || bad "swift test 失敗時結束碼要原樣傳回 7(是 $rc)"

# 6. 到期:印出沒結束的測試,結束整個 swift test(後面的步驟才不會被它佔住),以 124 結束。
rc=0; WATCHDOG_DEADLINE=1 SWIFT_TEST_COMMAND="$work/fake-hang" sh scripts/swift-test-watchdog.sh > "$work/hang.out" 2>&1 || rc=$?
[ "$rc" -eq 124 ] || bad "到期的結束碼應為 124(是 $rc)"
grep -qF "$hung" "$work/hang.out" || bad "到期沒印出沒結束的測試:$(cat "$work/hang.out")"
kill -0 "$(cat "$work/bin/helper.pid")" 2>/dev/null && bad "到期後測試程序還在"

# 7. 到期時還沒有測試程序:說明不是卡在測試。
rc=0; WATCHDOG_DEADLINE=1 SWIFT_TEST_COMMAND="$work/fake-build-hang" sh scripts/swift-test-watchdog.sh > "$work/build.out" 2>&1 || rc=$?
[ "$rc" -eq 124 ] || bad "編譯階段到期的結束碼應為 124(是 $rc)"
grep -qF '編譯或載入階段' "$work/build.out" || bad "沒有測試程序時沒說明"

# 8. 執行中被中止(取消、逾時):一樣結束整個 swift test,不留下背景程序。
rm -f "$work/bin/helper.pid"
WATCHDOG_DEADLINE=3600 SWIFT_TEST_COMMAND="$work/fake-hang" sh scripts/swift-test-watchdog.sh > "$work/term.out" 2>&1 &
watchdog=$!
i=0
until [ -s "$work/bin/helper.pid" ] || [ "$i" -ge 100 ]; do i=$((i + 1)); sleep 0.1; done
kill -TERM "$watchdog"
rc=0; wait "$watchdog" || rc=$?
[ "$rc" -eq 143 ] || bad "被中止的結束碼應為 143(是 $rc)"
helper="$(cat "$work/bin/helper.pid")"
if kill -0 "$helper" 2>/dev/null; then bad "被中止後測試程序還在"; kill -KILL "$helper"; fi

# 9. mutation:名單的守門要真的有效。
mut() { # 名稱 sed 腳本
  sed_mutation "$1" "$2" scripts/unfinished-tests.sh "$work/mut.sh" || return 0
  if check_list "$work/mut.sh" 2>/dev/null; then bad "mutation 沒被擋下:$1"; fi
}
mut "不認得結束" 's/"testEnded"/"testEnde"/'
mut "不認得略過" 's/"testSkipped"/"testSkippe"/'
mut "不認得開始" 's/"testStarted"/"testStarte"/'
mut "半行就整份失敗" 's/fromjson?/fromjson/'
[ "$fail" -eq 0 ] && echo "OK"
exit "$fail"
