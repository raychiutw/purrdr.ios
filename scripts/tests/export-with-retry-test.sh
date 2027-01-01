#!/bin/sh
# scripts/export-with-retry.sh 的測試:以假的 xcodebuild(依序吐出預先寫好的輸出與結束碼)與假的 sleep(只記秒數)驗證重試規則。
set -eu
cd "$(dirname "$0")/../.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail=0
bad() { echo "FAIL: $1"; fail=1; }

# 假 xcodebuild:第 N 次呼叫讀 $work/reply.N(第一行結束碼,其餘是輸出),記下呼叫次數與參數。
cat > "$work/xcodebuild" <<'FAKE'
#!/bin/sh
n=$(($(cat "$FAKE_DIR/calls" 2>/dev/null || echo 0) + 1))
echo "$n" > "$FAKE_DIR/calls"
echo "$*" >> "$FAKE_DIR/args"
reply="$FAKE_DIR/reply.$n"
[ -f "$reply" ] || { echo "沒有第 $n 次的預設回應"; exit 99; }
tail -n +2 "$reply"
exit "$(head -1 "$reply")"
FAKE
cat > "$work/sleep" <<'FAKE'
#!/bin/sh
echo "$1" >> "$FAKE_DIR/sleeps"
FAKE
chmod +x "$work/xcodebuild" "$work/sleep"

# run <名稱> <模式> <期望結束碼> <期望呼叫次數> <期望 sleep 序列> <回應 1> [回應 2 …](回應格式「結束碼|輸出」)
run() {
  name="$1"; mode="$2"; want_status="$3"; want_calls="$4"; want_sleeps="$5"; shift 5
  case_dir="$work/case-$(echo "$name" | cksum | cut -d' ' -f1)"
  mkdir -p "$case_dir"
  i=1
  for r in "$@"; do
    printf '%s\n%s\n' "${r%%|*}" "${r#*|}" > "$case_dir/reply.$i"
    i=$((i + 1))
  done
  status=0
  FAKE_DIR="$case_dir" XCODEBUILD="$work/xcodebuild" SLEEP="$work/sleep" RUNNER_TEMP="$case_dir" \
    sh -c 'bash scripts/export-with-retry.sh "$0" -archivePath a.xcarchive -exportPath out' "$mode" > "$case_dir/out" 2>&1 || status=$?
  calls="$(cat "$case_dir/calls" 2>/dev/null || echo 0)"
  sleeps=""
  if [ -f "$case_dir/sleeps" ]; then sleeps="$(tr '\n' ' ' < "$case_dir/sleeps" | sed 's/ $//')"; fi
  [ "$status" = "$want_status" ] || bad "${name}:結束碼 ${status},預期 ${want_status}"
  [ "$calls" = "$want_calls" ] || bad "${name}:呼叫 ${calls} 次,預期 ${want_calls}"
  [ "$sleeps" = "$want_sleeps" ] || bad "${name}:sleep「${sleeps}」,預期「${want_sleeps}」"
  if ! grep -q -- '-exportArchive -archivePath a.xcarchive -exportPath out' "$case_dir/args" 2>/dev/null; then
    bad "${name}:沒有把參數原樣交給 xcodebuild -exportArchive"
  fi
}

run "第一次就成功" upload 0 1 "" "0|** EXPORT SUCCEEDED **"
run "逾時一次後成功,間隔 60 秒" upload 0 2 "60" "70|The request timed out." "0|ok"
run "逾時兩次就放棄,回傳第二次 xcodebuild 的結束碼" check 71 2 "60" "70|The request timed out." "71|The network connection was lost." "0|ok"
run "第一次逾時、第二次是其他錯誤也放棄" check 65 2 "60" "70|timed out" "65|error: No profiles for 'com.raychiu.purrdr' were found" "0|ok"
run "不是連線問題的錯誤不重試" check 65 1 "" "65|error: No profiles for 'com.raychiu.purrdr' were found"
run "上傳時 Apple 回重複上傳視為已送達" upload 0 1 "" "1|ITMS-90189: Redundant Binary Upload"
run "簽章檢查匯出遇到重複上傳字樣不算成功" check 1 1 "" "1|ITMS-90189: Redundant Binary Upload"

status=0
XCODEBUILD="$work/xcodebuild" bash scripts/export-with-retry.sh bogus -x > /dev/null 2>&1 || status=$?
[ "$status" -ne 0 ] || bad "不認得的模式要失敗"

if [ "$fail" -ne 0 ]; then exit 1; fi
echo "export-with-retry: 全部通過"
