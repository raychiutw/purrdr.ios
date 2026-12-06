#!/bin/sh
# app 環境(beta／正式)的建置設定(#882、ADR-0026)。
#
# 用法:
#   scripts/app-environment.sh <Debug|Release> [commit]   印出該設定的 PURRDR_APP_ENVIRONMENT 與 PURRDR_BACKEND_URL(各一行)
#   scripts/app-environment.sh check-release [commit]     確認 Release 是 production 且後台網址不是 stage(CI 的 app-environment job)
#   scripts/app-environment.sh beta-settings              印出 beta build 要加在 xcodebuild 後面的設定(TestFlight 的 beta 流程用,#910)
#
# 測試可用環境變數 PURRDR_PROJECT_FILE 指向另一份 project.pbxproj。
# 不是剛好一筆設定就失敗(漏設或重複設定都不接受)。
set -eu

# stage 後台(purrdr.server 的 env.stage,worker 名稱 purrdr-backend-stage,見該 repo 的 docs/backend.md「stage 環境」)。
# **未證實**:這個網址是依命名規則推得,stage 後台建好前(#912)沒有實測過;第一次 beta build 要實機確認(docs/launch/checklist.md 2.8)。
# stage 網址只寫在這裡,不寫進 app 原始碼:正式 build 才不會把它編進執行檔。
STAGE_BACKEND_URL="https://purrdr-backend-stage.lean-lean.workers.dev"

project="${PURRDR_PROJECT_FILE:-src/App/Purrdr.xcodeproj/project.pbxproj}"

setting() { # 設定名稱 設定檔 [commit]
  key="$1"; configuration="$2"; commit="${3:-}"
  if [ -n "$commit" ]; then
    source="$(git show "$commit:src/App/Purrdr.xcodeproj/project.pbxproj")"
  else
    source="$(cat "$project")"
  fi
  values="$(printf '%s\n' "$source" | awk -v want="$configuration" -v key="$key" '
    /buildSettings = \{/ { inside = 1; value = ""; next }
    inside && index($0, key " = ") { value = $0; sub(".*" key " = ", "", value); sub(/;[ \t]*$/, "", value); gsub(/"/, "", value) }
    inside && /^\t\t\t\};/ { inside = 0; next }
    /^\t\t\tname = / {
      name = $0; sub(/^\t\t\tname = /, "", name); sub(/;.*/, "", name)
      if (name == want && value != "") print value
      value = ""
    }
  ')"
  count="$(printf '%s\n' "$values" | grep -c . || true)"
  if [ "$count" -ne 1 ]; then
    echo "${commit:-工作目錄} 的 $configuration 找不到唯一一筆 $key:" $values >&2
    return 1
  fi
  printf '%s\n' "$values"
}

case "${1:?用法:$0 <Debug|Release|check-release|beta-settings> [commit]}" in
  beta-settings)
    echo "PURRDR_APP_ENVIRONMENT=beta PURRDR_BACKEND_URL=$STAGE_BACKEND_URL"
    ;;
  check-release)
    commit="${2:-}"
    environment="$(setting PURRDR_APP_ENVIRONMENT Release "$commit")"
    url="$(setting PURRDR_BACKEND_URL Release "$commit")"
    if [ "$environment" != "production" ]; then
      echo "Release 的 PURRDR_APP_ENVIRONMENT 是 $environment,上架版必須是 production(ADR-0026)" >&2
      exit 1
    fi
    case "$url" in
      "$STAGE_BACKEND_URL"*|*stage*)
        echo "Release 的 PURRDR_BACKEND_URL 是 $url,上架版不能連 stage(ADR-0026)" >&2
        exit 1
        ;;
      https://*) ;;
      *)
        echo "Release 的 PURRDR_BACKEND_URL 不是 https 網址:$url" >&2
        exit 1
        ;;
    esac
    ;;
  Debug|Release)
    echo "PURRDR_APP_ENVIRONMENT=$(setting PURRDR_APP_ENVIRONMENT "$1" "${2:-}")"
    echo "PURRDR_BACKEND_URL=$(setting PURRDR_BACKEND_URL "$1" "${2:-}")"
    ;;
  *)
    echo "用法:$0 <Debug|Release|check-release|beta-settings> [commit]" >&2
    exit 2
    ;;
esac
