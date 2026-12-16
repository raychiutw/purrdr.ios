#!/bin/sh
# 守住 beta build workflow 的結構(#910、ADR-0026);CI 的 app-environment job 與本機都能跑。
# 用法:scripts/check-beta-workflow.sh [workflow 路徑]
set -eu
cd "$(dirname "$0")/.."
file="${1:-.github/workflows/testflight-beta.yml}"
fail=0
. scripts/workflow-guards.sh
need() { # 說明 pattern
  if ! grep -qE -- "$2" "$file"; then echo "$file 缺少:$1" >&2; fail=1; fi
}
forbid() { # 說明 pattern
  if grep -qE -- "$2" "$file"; then echo "$file 不可以有:$1" >&2; fail=1; fi
}

need "合併進 master 自動觸發" '^    branches: \[master\]'
forbid "paths 白名單篩選(只允許 paths-ignore 固定清單)" '^    paths:'
need "略過只改文件的合併(#1388)" '^    paths-ignore:'
ignored="$(awk '/^    paths-ignore:/{f=1;next} f&&/^      - /{sub(/^      - /,"");print;next} f{f=0}' "$file")"
expected="$(printf '%s\n' "'**/*.md'" "'docs/**'")"
if [ "$ignored" != "$expected" ]; then echo "$file 的 paths-ignore 必須剛好是 '**/*.md'、'docs/**'(不多不少)" >&2; fail=1; fi
forbid "手動觸發(beta 只由合併觸發;正式 build 才手動)" '^  workflow_dispatch:'
need "以 beta-settings 覆寫環境與後台網址" 'scripts/app-environment\.sh beta-settings'
need "stage 網址來自 Actions 變數(#958)" 'PURRDR_STAGE_BACKEND_URL: \$\{\{ vars\.PURRDR_STAGE_BACKEND_URL \}\}'
need "archive 的是 Purrdr Beta scheme" '-scheme "Purrdr Beta"'
need "archive 用 Beta 設定" '-configuration Beta'
forbid "archive 用正式 scheme 或 Release 設定(會產出正式 App)" '-scheme Purrdr |-configuration Release'
need "Beta bundle id" 'beta_bundle_id="com\.raychiu\.purrdr\.beta"'
need "Beta App Group" 'beta_app_group="group\.com\.raychiu\.purrdr\.beta"'
need "Beta URL scheme" 'beta_url_scheme="purrdr-beta"'
need "archive 後核對 CFBundleIdentifier 是 Beta id" 'archive 的 CFBundleIdentifier 是'
need "archive 後核對 URL scheme 是 purrdr-beta" 'CFBundleURLTypes:0:CFBundleURLSchemes:0'
need "擴充 bundle id 核對" 'Beta App 的擴充必須是'
need "entitlements 的 App Group 變數先展開再簽" 'sed "s/\\\$\(PURRDR_APP_GROUP\)/\$beta_app_group/g"'
need "App Group 檢查用 Beta 值" '\$app_group" != "\$beta_app_group"'
forbid "正式 App Group 值" 'group\.com\.raychiu\.purrdr[^.]'
forbid "把正式 bundle id 當 TestFlight 目標" '--bundle-id com\.raychiu\.purrdr( |$)'
need "TestFlight 等待指向 Beta bundle id" '--bundle-id "\$beta_bundle_id"'
need "把 beta 設定帶進 xcodebuild" '"\$\{beta_settings\[@\]\}"'
need "archive 後確認環境值是 beta" 'PurrdrAppEnvironment'
forbid "正式 build 的 stage 掃描(beta 會連 stage,掃了必失敗)" 'scan-archive-for-stage\.sh'
forbid "正式 build 的發版前檢查" 'production-preflight\.sh'
forbid "建立 GitHub Release" 'gh release create'
need "beta 版本號由 beta-version.sh 在建置時算出(#1207)" 'beta_version="\$\(scripts/beta-version\.sh HEAD\)"'
need "以命令列 MARKETING_VERSION 覆寫版本號" 'MARKETING_VERSION="\$beta_version"'
need "checkout 取完整歷史(算 tag 之後的次數)" 'fetch-depth: 0'
need "checkout 取 tag" 'fetch-tags: true'
need "archive 後核對 app 與 extension 的版本是算出來的值" 'CFBundleShortVersionString'
need "版本不符就失敗" '必須是 \$beta_version'
forbid "改寫專案檔的版本號(專案檔的 MARKETING_VERSION 只在發版 PR 改)" 'agvtool|sed -i[^#]*pbxproj|PlistBuddy[^#]*pbxproj'
forbid "命令列以外的版本號寫法(例如固定值)" 'MARKETING_VERSION="?[0-9]'
need "build 號用 GITHUB_RUN_ID" 'CURRENT_PROJECT_VERSION="\$GITHUB_RUN_ID"'
need "只在 master 上傳" "github\.ref == 'refs/heads/master'"
need "entitlements 檢查" '匯出的 App entitlements 不對'
need "App Group 檢查" 'App Group 不對'
need "上傳等 TestFlight 可測試" 'wait-for-testflight\.rb'
need "保留 dSYM" 'actions/upload-artifact'
need "PR 的 CI 沒過先跑 ci.yml" 'uses: \./\.github/workflows/ci\.yml'
need "上傳經逾時重試" 'export_with_retry upload \\'
need "簽章檢查匯出經逾時重試" 'export_with_retry check \\'
forbid "不經重試的 exportArchive(向 Apple 連線逾時會讓整個 build 白做)" 'xcodebuild -exportArchive \\$'
need "重跑時取回先前的 archive" 'actions/download-artifact@'
need "有沿用 archive 時略過編譯" "steps\\.reuse\\.outputs\\.reused != 'true'"
need "保存 archive 供重跑" 'PurrdrBeta-archive-\$\{\{ github\.run_id \}\}'

# 發版守門四條不變式(#1391,函式在 scripts/workflow-guards.sh)。
# 容錯允許清單(每項附理由):
#   步驟「取回先前的 archive」「保存 archive」「上傳 archive」:重跑沿用 archive 只是省編譯時間,
#   失敗就當作沒有、照常重新 archive,不影響 build 與上傳結果。
#   `|| true` 在 PlistBuddy 讀 entitlements 與 codesign 匯出 entitlements 的那幾行:讀不到得到空字串,
#   後面緊接著逐項比對期望值,空值一律失敗,所以不是吞錯。
TOLERATED_STEPS='取回先前的 archive|保存 archive|上傳 archive'
TOLERATED_LINES="PlistBuddy -c 'Print :|codesign -d --entitlements"
guard_pins_commit "$file" || fail=1
guard_no_error_tolerance "$file" || fail=1
guard_secrets_step_scoped "$file" || fail=1
guard_concurrency "$file" testflight-beta || fail=1
exit "$fail"
