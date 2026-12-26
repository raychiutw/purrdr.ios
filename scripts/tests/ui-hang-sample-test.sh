#!/bin/sh
# scripts/ui-hang-sample.sh 的測試(#1690)。假的 pgrep 與 sample 記錄收到的參數,不開模擬器。
# 觸發行取自真實的失敗紀錄(2026-12-26 日常組 testWelcomeNoHostsGuideAndDemo)。
set -eu
cd "$(dirname "$0")/../.."
. scripts/tests/mutation-helper.sh
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail=0
bad() { echo "FAIL: $1"; fail=1; }

mkdir "$work/bin"
cat > "$work/bin/pgrep" <<'F'
#!/bin/sh
echo "$*" >> "$FAKE_LOG.pgrep"
[ -n "${FAKE_PID:-}" ] || exit 1
echo "$FAKE_PID"
F
# 像真的 sample:把結果寫到 -file 指定的檔案。
cat > "$work/bin/sample" <<'F'
#!/bin/sh
echo "$1" >> "$FAKE_LOG.sample"
while [ "$1" != "-file" ]; do shift; done
printf 'Call graph:\n    主執行緒的堆疊\nBinary Images:\n  不必印的清單\n' > "$2"
F
chmod +x "$work"/bin/*

normal='    t =    10.26s         Wait for com.raychiu.purrdr to idle'
hung='    t =    70.35s             App event loop idle notification not received, will attempt to continue.'
animating='    t =    71.35s             App animations complete notification not received, will attempt to continue.'

run() { # 腳本 pid 輸入檔:輸出在 $work/out,擷取檔在 $work/dir
  rm -rf "$work/dir" "$work"/log.*
  PATH="$work/bin:$PATH" FAKE_LOG="$work/log" FAKE_PID="$2" bash "$1" SIM-UDID "$work/dir" < "$3" > "$work/out" 2>&1
}
samples() { if [ -f "$work/log.sample" ]; then grep -c . "$work/log.sample"; else echo 0; fi; }

printf '%s\n' "開始" "$normal" "結束" > "$work/normal.txt"
printf '%s\n' "開始" "$hung" "結束" > "$work/hung.txt"
printf '%s\n' "$animating" > "$work/animating.txt"
printf '%s\n' "$hung" "$hung" "$hung" "$hung" "$hung" > "$work/many.txt"
printf '沒有換行的最後一行' > "$work/cut.txt"

check() { # 腳本
  # 1. 沒卡住:輸出原樣透出,不擷取、不留檔案。
  run "$1" 4242 "$work/normal.txt" || return 1
  cmp -s "$work/normal.txt" "$work/out" || return 1
  [ "$(samples)" -eq 0 ] && [ ! -e "$work/dir" ] || return 1
  # 2. 卡住:原本每一行都還在;擷取指定模擬器裡的 app,印出堆疊與檔案位置,不印 Binary Images。
  run "$1" 4242 "$work/hung.txt" || return 1
  for line in "開始" "$hung" "結束"; do grep -qxF -- "$line" "$work/out" || return 1; done
  [ "$(cat "$work/log.sample" 2>/dev/null)" = 4242 ] || return 1
  grep -qF 'SIM-UDID' "$work/log.pgrep" && grep -qF 'Purrdr\.app/Purrdr' "$work/log.pgrep" || return 1
  grep -qF '主執行緒的堆疊' "$work/out" || return 1
  grep -qF '不必印的清單' "$work/out" && return 1
  [ "$(ls "$work/dir" | wc -l)" -eq 1 ] && grep -qF "$work/dir/" "$work/out" || return 1
  # 3. 動畫一直沒回報結束也擷取。
  run "$1" 4242 "$work/animating.txt" && [ "$(samples)" -eq 1 ] || return 1
  # 4. 一直重複時最多 3 次,各自一個檔案。
  run "$1" 4242 "$work/many.txt" && [ "$(samples)" -eq 3 ] && [ "$(ls "$work/dir" | wc -l)" -eq 3 ] || return 1
  # 5. 找不到 app:說明,不失敗。
  run "$1" "" "$work/hung.txt" && [ "$(samples)" -eq 0 ] && grep -qF '找不到' "$work/out" || return 1
  # 6. 最後一行沒有換行也不漏。
  run "$1" 4242 "$work/cut.txt" && grep -qF '沒有換行的最後一行' "$work/out" || return 1
}
check scripts/ui-hang-sample.sh || bad "擷取規則不符"

# ui-test.sh 真的接上,而且結束碼是 xcodebuild 的。
cat > "$work/bin/xcrun" <<'F'
#!/bin/sh
case "$*" in *"list devices"*) echo '{"devices":{"iOS":[{"name":"iPhone 17","udid":"SIM-UDID"}]}}' ;; esac
F
cat > "$work/bin/xcodebuild" <<'F'
#!/bin/sh
[ "${NSUnbufferedIO:-}" = YES ] || exit 99
cat "$FAKE_OUTPUT"; exit "$FAKE_RC"
F
chmod +x "$work"/bin/*
ui_test() { # 腳本 結束碼
  rm -f "$work"/log.*
  rc=0
  PATH="$work/bin:$PATH" PURRDR_UITEST_LOCKED=1 FAKE_LOG="$work/log" FAKE_PID=4242 FAKE_OUTPUT="$work/hung.txt" FAKE_RC="$2" \
    PURRDR_HANG_DIR="$work/uidir" bash "$1" --no-reset-keyboard > "$work/out" 2>&1 || rc=$?
  [ "$rc" -eq "$2" ] && [ "$(samples)" -eq 1 ] && grep -qF 'SIM-UDID' "$work/log.pgrep"
}
ui_test scripts/ui-test.sh 0 || bad "ui-test.sh 成功時結束碼或擷取不符"
ui_test scripts/ui-test.sh 65 || bad "ui-test.sh 要傳回 xcodebuild 的結束碼並擷取"

mutate() { # 名稱 sed
  sed_mutation "$1" "$2" scripts/ui-hang-sample.sh "$work/mutant.sh" || return 0
  if check "$work/mutant.sh"; then bad "$1 沒被擋下"; fi
}
if [ "$fail" -eq 0 ]; then
  mutate "不認得觸發行" 's/notification not received/沒有這種行/'
  mutate "不限制次數" 's/-lt 3/-lt 99/'
  mutate "不看模擬器" 's/\$udid/OTHER/g'
  mutate "不透出原本的輸出" 's/^  printf .*line.*$/  :/'
  # ui-test.sh 沒有 pipefail 就會吞掉失敗
  sed_mutation "ui-test.sh 吞掉失敗" 's/^set -euo pipefail/set -eu/' scripts/ui-test.sh "$work/ui-mutant.sh" && {
    sed "s|^repo=.*|repo=\"$PWD\"|" "$work/ui-mutant.sh" > "$work/ui-mutant2.sh"
    if ui_test "$work/ui-mutant2.sh" 65; then bad "ui-test.sh 吞掉失敗 沒被擋下"; fi
  }
fi
[ "$fail" -eq 0 ] && echo "ui-hang-sample 測試通過"
exit "$fail"
