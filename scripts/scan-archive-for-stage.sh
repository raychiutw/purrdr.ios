#!/bin/sh
# 掃 archive(或 .app)輸出的 Info.plist 與所有檔案,確認正式 build 不含 stage 後台網址(#882、ADR-0026)。
# 用法:scripts/scan-archive-for-stage.sh <.xcarchive 或 .app 路徑>
# 檢查:(1) 找得到 app 的 Info.plist;(2) 環境值是 production;(3) 整個 app 內(含執行檔)沒有 stage 網址。
# 本機可跑;testflight 正式 build workflow 在 archive 後呼叫它(#911)。
set -eu

target="${1:?用法:$0 <.xcarchive 或 .app 路徑>}"

if [ ! -e "$target" ]; then
  echo "找不到 $target" >&2
  exit 1
fi

case "$target" in
  *.xcarchive) root="$target/Products/Applications" ;;
  *) root="$target" ;;
esac
[ -d "$root" ] || { echo "找不到 app 內容:$root" >&2; exit 1; }

# stage 完整網址來自環境變數 PURRDR_STAGE_BACKEND_URL(#958,不放 repo);沒設時只掃名稱樣式 purrdr-backend-stage。
stage_host="${PURRDR_STAGE_BACKEND_URL:-purrdr-backend-stage}"
stage_host="${stage_host#https://}"
stage_host="${stage_host%%/*}"

# app 本體的 Info.plist(不是資源 bundle 或 extension 裡的)。
if [ -f "$root/Info.plist" ]; then
  plist="$root/Info.plist"
else
  plist="$(find "$root" -mindepth 2 -maxdepth 2 -name Info.plist -path '*.app/Info.plist' | head -1)"
fi
if [ -z "$plist" ]; then
  echo "$root 裡找不到 Info.plist" >&2
  exit 1
fi

environment="$(plutil -extract PurrdrAppEnvironment raw -o - "$plist" 2>/dev/null || LC_ALL=C tr -d '\n\r' < "$plist" | sed -n 's/.*<key>PurrdrAppEnvironment<\/key>[[:space:]]*<string>\([^<]*\)<\/string>.*/\1/p')"
if [ "$environment" != "production" ]; then
  echo "${plist} 的 PurrdrAppEnvironment 是「${environment}」,正式 build 必須是 production" >&2
  exit 1
fi

# -a:把二進位當文字掃;-r:整個 app(執行檔、Info.plist、framework、資源)。
if grep -arlE "purrdr-backend-stage|$stage_host" "$root" >/dev/null 2>&1; then
  echo "正式 build 含 stage 後台網址:" >&2
  grep -arlE "purrdr-backend-stage|$stage_host" "$root" >&2
  exit 1
fi
echo "OK:$root 的環境是 production,不含 stage 網址"
