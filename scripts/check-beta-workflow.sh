#!/bin/sh
# 守住 beta build workflow 的結構(#910、ADR-0026);CI 的 app-environment job 與本機都能跑。
# 用法:scripts/check-beta-workflow.sh [workflow 路徑]
set -eu
cd "$(dirname "$0")/.."
file="${1:-.github/workflows/testflight-beta.yml}"
fail=0
cmds="$(ruby scripts/workflow-guards.rb "$file" --print-commands)"
need() { # 說明 pattern
  if ! grep -qE -- "$2" "$file"; then echo "$file 缺少:$1" >&2; fail=1; fi
}
need_cmd() { # 說明 pattern:只看 run 步驟「實際會執行的指令」(去掉 shell 註解,行尾 # 也不算,#1396)
  if ! printf '%s\n' "$cmds" | grep -qE -- "$2"; then echo "$file 缺少(實際執行的指令):$1" >&2; fail=1; fi
}
forbid() { # 說明 pattern
  if grep -qE -- "$2" "$file"; then echo "$file 不可以有:$1" >&2; fail=1; fi
}
# 指定步驟的 with 有某個值(以 YAML 結構判斷,註解或別的步驟不算)。用法:need_with 說明 步驟名稱 key 值
need_with() {
  if ! ruby -ryaml -e 'w=YAML.safe_load(File.read(ARGV[0]), aliases: true); s=w.fetch("jobs").values.flat_map { |j| j["steps"] || [] }.find { |x| x["name"] == ARGV[1] }; exit(s && (s["with"]||{})[ARGV[2]].to_s == ARGV[3] ? 0 : 1)' "$file" "$2" "$3" "$4"; then
    echo "$file 缺少:$1" >&2; fail=1
  fi
}

need "合併進 master 自動觸發" '^    branches: \[master\]'
forbid "paths 白名單篩選(只允許 paths-ignore 固定清單)" '^    paths:'
need "略過只改文件的合併(#1388)" '^    paths-ignore:'
ignored="$(awk '/^    paths-ignore:/{f=1;next} f&&/^      - /{sub(/^      - /,"");print;next} f{f=0}' "$file")"
expected="$(printf '%s\n' "'**/*.md'" "'docs/**'")"
if [ "$ignored" != "$expected" ]; then echo "$file 的 paths-ignore 必須剛好是 '**/*.md'、'docs/**'(不多不少)" >&2; fail=1; fi
forbid "手動觸發(beta 只由合併觸發;正式 build 才手動)" '^  workflow_dispatch:'
need_cmd "以 beta-settings 覆寫環境與後台網址" 'scripts/app-environment\.sh beta-settings'
need "stage 網址來自 Actions 變數(#958)" 'PURRDR_STAGE_BACKEND_URL: \$\{\{ vars\.PURRDR_STAGE_BACKEND_URL \}\}'
need_cmd "archive 的是 Purrdr Beta scheme" '-scheme "Purrdr Beta"'
need_cmd "archive 用 Beta 設定" '-configuration Beta'
forbid "archive 用正式 scheme 或 Release 設定(會產出正式 App)" '-scheme Purrdr |-configuration Release'
need_cmd "Beta bundle id" 'beta_bundle_id="com\.raychiu\.purrdr\.beta"'
need_cmd "Beta App Group" 'beta_app_group="group\.com\.raychiu\.purrdr\.beta"'
need_cmd "Beta URL scheme" 'beta_url_scheme="purrdr-beta"'
need_cmd "archive 後核對 CFBundleIdentifier 是 Beta id" 'archive 的 CFBundleIdentifier 是'
need_cmd "archive 後核對 URL scheme 是 purrdr-beta" 'CFBundleURLTypes:0:CFBundleURLSchemes:0'
need_cmd "擴充 bundle id 核對" 'Beta App 的擴充必須是'
need_cmd "entitlements 的 App Group 變數先展開再簽" 'sed "s/\\\$\(PURRDR_APP_GROUP\)/\$beta_app_group/g"'
need_cmd "App Group 檢查用 Beta 值" '!= "\$beta_app_group \$beta_app_group \$beta_app_group"'
forbid "正式 App Group 值" 'group\.com\.raychiu\.purrdr[^.]'
forbid "把正式 bundle id 當 TestFlight 目標" '--bundle-id com\.raychiu\.purrdr( |$)'
need_cmd "TestFlight 等待指向 Beta bundle id" '--bundle-id "\$beta_bundle_id"'
need_cmd "把 beta 設定帶進 xcodebuild" '"\$\{beta_settings\[@\]\}"'
need_cmd "archive 後確認環境值是 beta" 'PurrdrAppEnvironment'
forbid "正式 build 的 stage 掃描(beta 會連 stage,掃了必失敗)" 'scan-archive-for-stage\.sh'
forbid "正式 build 的發版前檢查" 'production-preflight\.sh'
forbid "建立 GitHub Release" 'gh release create'
need_cmd "beta 版本號由 beta-version.sh 在建置時算出(#1207)" 'beta_version="\$\(scripts/beta-version\.sh HEAD\)"'
need_cmd "以命令列 MARKETING_VERSION 覆寫版本號" 'MARKETING_VERSION="\$beta_version"'
need "checkout 取完整歷史(算 tag 之後的次數)" 'fetch-depth: 0'
need "checkout 取 tag" 'fetch-tags: true'
need_cmd "archive 後核對 app 與 extension 的版本是算出來的值" 'CFBundleShortVersionString'
need_cmd "版本不符就失敗" '必須是 \$beta_version'
forbid "改寫專案檔的版本號(專案檔的 MARKETING_VERSION 只在發版 PR 改)" 'agvtool|sed -i[^#]*pbxproj|PlistBuddy[^#]*pbxproj'
forbid "命令列以外的版本號寫法(例如固定值)" 'MARKETING_VERSION="?[0-9]'
need_cmd "build 號用 GITHUB_RUN_ID" 'CURRENT_PROJECT_VERSION="\$GITHUB_RUN_ID"'
need "只在 master 上傳" "github\.ref == 'refs/heads/master'"
need_cmd "entitlements 檢查" '匯出的 App entitlements 不對'
need_cmd "App Group 檢查" 'App Group 不對'
need_cmd "上傳等 TestFlight 可測試" 'wait-for-testflight\.rb'
need "保留 dSYM" 'actions/upload-artifact'
need "PR 的 CI 沒過先跑 ci.yml" 'uses: \./\.github/workflows/ci\.yml'
need_cmd "上傳經逾時重試" 'scripts/export-with-retry\.sh upload \\'
need_cmd "簽章檢查匯出經逾時重試" 'scripts/export-with-retry\.sh check \\'
forbid "不經重試的 exportArchive(向 Apple 連線逾時會讓整個 build 白做)" 'xcodebuild -exportArchive \\$'
need "重跑時取回先前的 archive" 'actions/download-artifact@'
need "有沿用 archive 時略過編譯" "steps\\.reuse\\.outputs\\.reused != 'true'"
need "保存 archive 供重跑" 'PurrdrBeta-archive-\$\{\{ github\.run_id \}\}'
need_with "重跑時 dSYM 覆寫同名 artifact(否則 409,整個 deploy 變紅)" "上傳 dSYM" overwrite true
need_with "重跑時 archive 覆寫同名 artifact" "上傳 archive" overwrite true

# 發版守門結構式不變式(#1391):鎖 commit、不容錯、機密只在步驟 env、concurrency 分開。
# 以 YAML 語法樹判斷(scripts/workflow-guards.rb,不靠縮排或 pattern 黑名單)。
# if 允許清單(每行附理由):scripts/workflow-tolerated/common-if.tsv(兩邊共用)加 beta-if.tsv(獨有);不在清單的步驟與 job 條件(含 if: false)一律擋(#1396)。
# 容錯允許清單(每行附理由):scripts/workflow-tolerated/common.tsv(兩邊共用)加 beta.tsv(獨有)(`|| true` 只在讀 entitlements 的行)。
# continue-on-error 只放行這三個步驟(完整名稱):重跑沿用 archive 只是省編譯時間,失敗就當作沒有、照常重新 archive。
if ! ruby scripts/workflow-guards.rb "$file" --group testflight-beta --tolerated scripts/workflow-tolerated/common.tsv --tolerated scripts/workflow-tolerated/beta.tsv --allowed-if scripts/workflow-tolerated/common-if.tsv --allowed-if scripts/workflow-tolerated/beta-if.tsv \
  --tolerate-step "取回先前的 archive(重跑時)" --tolerate-step "保存 archive(重跑時可略過編譯)" --tolerate-step "上傳 archive"; then
  fail=1
fi
exit "$fail"
