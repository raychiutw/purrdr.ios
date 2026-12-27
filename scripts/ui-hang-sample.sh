#!/bin/bash
# UI 測試中 app 卡住時,擷取它的主執行緒堆疊(#1690)。scripts/ui-test.sh 會接上,不必另外執行。
# 用法:xcodebuild test … 2>&1 | scripts/ui-hang-sample.sh <模擬器 UDID> <存放資料夾>
# - 原樣透出讀到的每一行;XCTest 說等不到 app 閒置(「… notification not received」)時擷取,一次執行最多 3 次。
#   用 XCTest 自己的判斷,不另外計時。這時 app 通常還卡著,測試還沒結束它。
# - 全文存成檔案,輸出印檔案位置與各執行緒的堆疊。堆疊顯示主執行緒閒著,表示是動畫或測試在等,不是主執行緒卡住。
# - 找不到 app 或擷取失敗只印說明,不影響測試結果。
set -u
trap "" INT # Ctrl-C 時讀到 xcodebuild 收尾完才結束
udid="$1"
dir="$2"
count=0

capture() {
  local pid file
  pid="$(pgrep -f "/Devices/$udid/.*/Purrdr\.app/Purrdr" | head -1)"
  if [ -z "$pid" ]; then echo "[ui-hang] 找不到執行中的 app,沒有擷取"; return; fi
  mkdir -p "$dir"
  file="$dir/$(date +%Y%m%d-%H%M%S)-$pid-$count.txt"
  if sample "$pid" 3 -mayDie -file "$file" > /dev/null 2>&1 && [ -s "$file" ]; then
    echo "=== [ui-hang] app 沒有回到閒置,堆疊存在 $file ==="
    sed '/^Binary Images:/,$d' "$file"
    echo "=== [ui-hang] 以上 ==="
  else
    echo "[ui-hang] 擷取失敗(pid $pid)"
  fi
}

while IFS= read -r line || [ -n "$line" ]; do
  printf '%s\n' "$line"
  case "$line" in
    *"notification not received"*)
      if [ "$count" -lt 3 ]; then count=$((count + 1)); capture; fi ;;
  esac
done
exit 0
