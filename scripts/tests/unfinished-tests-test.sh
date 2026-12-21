#!/bin/sh
# scripts/unfinished-tests.sh 與 scripts/swift-test-watchdog.sh 的測試(#1468)。
# fixture 是真實的 swift test 輸出:fixtures/swift-test-swifttesting.txt(TerminalKeyKittyTests,Swift Testing)、
# fixtures/swift-test-xctest.txt(小 package 的 XCTest)。卡死的情境以刪掉結束行造出,不靠真實等待。
set -eu
cd "$(dirname "$0")/../.."
. scripts/tests/mutation-helper.sh
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail=0
bad() { echo "FAIL: $1"; fail=1; }
fx=scripts/tests/fixtures
tool=scripts/unfinished-tests.sh

# 1. 全部跑完:沒有未結束的測試。
for f in swift-test-swifttesting swift-test-xctest; do
  out="$(sh "$tool" "$fx/$f.txt")" || bad "$f 全部跑完時不該失敗"
  [ -z "$out" ] || bad "$f 全部跑完卻列出未結束的測試:$out"
done

# 2. Swift Testing:刪掉某條測試的結束行,就要被指出;其他的不能被列出。
hung="Kitty 模式下方向鍵、Page、功能鍵編碼不變,仍依 DECCKM"
grep -v "^✔ Test \"$hung\"" "$fx/swift-test-swifttesting.txt" | grep -v '^✔ Suite' | grep -v '^✔ Test run' > "$work/st-hung.txt"
out="$(sh "$tool" "$work/st-hung.txt")"
echo "$out" | grep -qF "$hung" || bad "Swift Testing:沒指出卡住的測試($out)"
[ "$(echo "$out" | grep -c '^  測試 ')" -eq 1 ] || bad "Swift Testing:只該列出一條測試($out)"
echo "$out" | grep -qF 'TerminalKey 的 Kitty 鍵盤協定編碼' || bad "Swift Testing:沒列出未結束的 Suite"

# 3. Swift Testing:失敗的測試(✘ ... failed)也算結束。
sed 's/^✔ Test "\(沒有 Kitty 旗標:既有.*\)" passed after .*/✘ Test "\1" failed after 0.002 seconds with 1 issue./' "$fx/swift-test-swifttesting.txt" > "$work/st-failed.txt"
cmp -s "$fx/swift-test-swifttesting.txt" "$work/st-failed.txt" && bad "失敗情境沒改到 fixture"
out="$(sh "$tool" "$work/st-failed.txt")"
[ -z "$out" ] || bad "失敗的測試被當成未結束:$out"

# 4. XCTest:刪掉 testTwo 的結束行。
grep -v "testTwo\]' failed" "$fx/swift-test-xctest.txt" > "$work/xc-hung.txt"
out="$(sh "$tool" "$work/xc-hung.txt")"
echo "$out" | grep -qF "XT.SampleXCTests testTwo" || bad "XCTest:沒指出卡住的測試($out)"
echo "$out" | grep -qF "testOne" && bad "XCTest:已通過的 testOne 被列出"

# 5. 同名測試(參數化或不同 suite)以次數相抵:開始 2 次、結束 1 次還是未結束。
printf '◇ Test "dup" started.\n◇ Test "dup" started.\n✔ Test "dup" passed after 0.1 seconds.\n' > "$work/dup.txt"
sh "$tool" "$work/dup.txt" | grep -qF 'dup' || bad "同名測試沒以次數相抵"

# 6. 從 stdin 讀。
sh "$tool" < "$work/xc-hung.txt" | grep -qF testTwo || bad "不能從 stdin 讀"

# 7. watchdog:swift test 的結束碼要原樣傳回(不吞掉失敗),輸出要原樣透出。
cat > "$work/fake-pass" <<'F'
#!/bin/sh
echo "◇ Test \"a\" started."; echo "✔ Test \"a\" passed after 0.1 seconds."; exit 0
F
cat > "$work/fake-fail" <<'F'
#!/bin/sh
echo "◇ Test \"a\" started."; echo "✘ Test \"a\" failed after 0.1 seconds with 1 issue."; exit 7
F
chmod +x "$work/fake-pass" "$work/fake-fail"
rc=0; WATCHDOG_DEADLINE=3600 SWIFT_TEST_COMMAND="$work/fake-pass" sh scripts/swift-test-watchdog.sh > "$work/pass.out" 2>&1 || rc=$?
[ "$rc" -eq 0 ] || bad "swift test 成功時 watchdog 結束碼應為 0(是 $rc)"
grep -qF 'passed after' "$work/pass.out" || bad "watchdog 沒透出 swift test 輸出"
grep -qF '尚未結束' "$work/pass.out" && bad "正常通過不該印卡死報告"
rc=0; WATCHDOG_DEADLINE=3600 SWIFT_TEST_COMMAND="$work/fake-fail" sh scripts/swift-test-watchdog.sh > "$work/fail.out" 2>&1 || rc=$?
[ "$rc" -eq 7 ] || bad "swift test 失敗時結束碼要原樣傳回 7(是 $rc)"

# 8. watchdog 到期時印出未結束的測試:假 swift test 開始一條測試後不結束,
#    直到報告出現在輸出才收尾(有迴圈上限,不會真的卡住)。期限 0 秒,不依賴真實時間長短。
cat > "$work/fake-hang" <<'F'
#!/bin/sh
echo "◇ Test \"stuck-one\" started."
i=0
until grep -qF '尚未結束' "$WATCHDOG_TEST_OUT" 2>/dev/null; do
  i=$((i + 1)); [ "$i" -le 300 ] || { echo "GAVE-UP"; exit 99; }
  sleep 0.1
done
exit 0
F
chmod +x "$work/fake-hang"
: > "$work/hang.out"
rc=0; WATCHDOG_TEST_OUT="$work/hang.out" WATCHDOG_DEADLINE=0 WATCHDOG_INTERVAL=1 SWIFT_TEST_COMMAND="$work/fake-hang" sh scripts/swift-test-watchdog.sh > "$work/hang.out" 2>&1 || rc=$?
[ "$rc" -eq 0 ] || bad "卡住情境結束碼(是 $rc)"
grep -qF 'stuck-one' "$work/hang.out" && grep -qF '尚未結束' "$work/hang.out" || bad "watchdog 到期沒印出未結束的測試"
grep -qF GAVE-UP "$work/hang.out" && bad "watchdog 沒有觸發"

# 9. mutation:守門要真的有效。
mut() { # 名稱 sed 腳本 檔案 [fixture]
  sed_mutation "$1" "$2" scripts/unfinished-tests.sh "$work/mut.sh" || return 0
  if [ -z "$(sh "$work/mut.sh" "$fx/swift-test-swifttesting.txt" 2>&1)" ] &&
     [ -z "$(sh "$work/mut.sh" "$work/st-failed.txt" 2>&1)" ] &&
     out="$(sh "$work/mut.sh" "$work/st-hung.txt")" && echo "$out" | grep -qF "$hung" &&
     [ -z "$(sh "$work/mut.sh" "$fx/swift-test-xctest.txt")" ] &&
     sh "$work/mut.sh" "$work/xc-hung.txt" | grep -qF testTwo; then
    bad "mutation 沒被擋下:$1"
  fi
}
mut "Swift Testing 不認得通過" 's/(passed|failed) after/(failed) after/g'
mut "XCTest 不認得開始" 's/\^Test Case/^Test Kase/'
mut "不認得失敗" 's/(passed|failed) after/(passed) after/g'
mut "XCTest 不認得結束" 's/(started\\.|passed|failed)/(started\\.)/'
[ "$fail" -eq 0 ] && echo "OK"
exit "$fail"
