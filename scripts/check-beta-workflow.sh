#!/bin/sh
# 守住 beta build workflow 的結構(#910、ADR-0026);CI 的 app-environment job 與本機都能跑。
# 用法:scripts/check-beta-workflow.sh [workflow 路徑]
set -eu
cd "$(dirname "$0")/.."
file="${1:-.github/workflows/testflight-beta.yml}"
fail=0
need() { # 說明 pattern
  if ! grep -qE -- "$2" "$file"; then echo "$file 缺少:$1" >&2; fail=1; fi
}
forbid() { # 說明 pattern
  if grep -qE -- "$2" "$file"; then echo "$file 不可以有:$1" >&2; fail=1; fi
}

need "合併進 master 自動觸發" '^    branches: \[master\]'
forbid "版號變動才上傳的 paths 篩選" '^    paths:'
forbid "手動觸發(beta 只由合併觸發;正式 build 才手動)" '^  workflow_dispatch:'
need "以 beta-settings 覆寫環境與後台網址" 'scripts/app-environment\.sh beta-settings'
need "stage 網址來自 Actions 變數(#958)" 'PURRDR_STAGE_BACKEND_URL: \$\{\{ vars\.PURRDR_STAGE_BACKEND_URL \}\}'
need "把 beta 設定帶進 xcodebuild" '"\$\{beta_settings\[@\]\}"'
need "archive 後確認環境值是 beta" 'PurrdrAppEnvironment'
forbid "正式 build 的 stage 掃描(beta 會連 stage,掃了必失敗)" 'scan-archive-for-stage\.sh'
forbid "正式 build 的發版前檢查" 'production-preflight\.sh'
forbid "建立 GitHub Release" 'gh release create'
need "build 號用 GITHUB_RUN_ID" 'CURRENT_PROJECT_VERSION="\$GITHUB_RUN_ID"'
need "只在 master 上傳" "github\.ref == 'refs/heads/master'"
need "entitlements 檢查" '匯出的 App entitlements 不對'
need "App Group 檢查" 'App Group 不對'
need "上傳等 TestFlight 可測試" 'wait-for-testflight\.rb'
need "保留 dSYM" 'actions/upload-artifact'
need "PR 的 CI 沒過先跑 ci.yml" 'uses: \./\.github/workflows/ci\.yml'
exit "$fail"
