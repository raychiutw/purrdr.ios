#!/bin/sh
# scripts/check-beta-workflow.sh 的守門測試(#910)。每個 mutation 都要讓守門轉紅:sh scripts/tests/beta-workflow-test.sh
set -u
cd "$(dirname "$0")/../.."
fail=0
pass() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }
expect_ok() { name="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$name"; else bad "$name(預期通過卻失敗)"; fi; }
expect_fail() { name="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$name(預期失敗卻通過)"; else pass "$name"; fi; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
wf=".github/workflows/testflight-beta.yml"
check() { sh scripts/check-beta-workflow.sh "$1"; }

expect_ok "目前的 beta workflow 通過" check "$wf"

mutate() { name="$1"; script="$2"; sed "$script" "$wf" > "$work/m.yml"; expect_fail "mutation:$name" check "$work/m.yml"; }
mutate "拿掉 beta 建置設定" 's/app-environment\.sh beta-settings/app-environment.sh Release/'
mutate "stage 網址不是來自 Actions 變數" 's/vars\.PURRDR_STAGE_BACKEND_URL/vars.OTHER/'
mutate "沒把 beta 設定帶進 xcodebuild" 's/"\${beta_settings\[@\]}"/PURRDR_X=1/'
mutate "改成不在 master 觸發" 's/branches: \[master\]/branches: [develop]/'
mutate "加回版號變動才上傳的 paths 篩選" 's/^    branches: \[master\]/    branches: [master]\
    paths:\
      - "src\/App\/Purrdr.xcodeproj\/project.pbxproj"/'
# 只改文件的合併不出 build(#1388):忽略清單固定為 **/*.md 與 docs/**,不多不少。
mutate "拿掉 paths-ignore 清單" '/^    paths-ignore:/,/^      - .docs\/\*\*.$/d'
mutate "paths-ignore 少一項" "/^      - 'docs\/\*\*'/d"
mutate "paths-ignore 多一項" "/^      - 'docs\/\*\*'/a\\
      - 'src/**'"
mutate "paths-ignore 換成別的項目" "s/^      - 'docs\/\*\*'/      - 'scripts\/**'/"
mutate "paths-ignore 改成 paths 白名單" 's/^    paths-ignore:/    paths:/'
mutate "加上 GitHub Release" '$a\
          gh release create v1'
mutate "build 號不是 run id" 's/CURRENT_PROJECT_VERSION="\$GITHUB_RUN_ID"/CURRENT_PROJECT_VERSION=1/'
mutate "拿掉 beta 環境檢查" '/PurrdrAppEnvironment/d'
mutate "拿掉等 TestFlight 可測試" 's/wait-for-testflight\.rb/true/'
mutate "拿掉 entitlements 檢查" '/匯出的 App entitlements 不對/d'
mutate "拿掉 dSYM 保留" 's/actions\/upload-artifact/actions\/noop/'
mutate "只在 master 上傳的條件拿掉" "s/github\.ref == 'refs\/heads\/master'/true/"
mutate "混進正式 build 的 stage 掃描" 's/CODE_SIGNING_ALLOWED=NO/CODE_SIGNING_ALLOWED=NO scripts\/scan-archive-for-stage.sh/'

mutate "拿掉 beta 版本號計算" 's/scripts\/beta-version\.sh HEAD/echo 1.0.0/'
mutate "拿掉 MARKETING_VERSION 覆寫" '/MARKETING_VERSION="\$beta_version"/d'
mutate "MARKETING_VERSION 寫死" 's/MARKETING_VERSION="\$beta_version"/MARKETING_VERSION=0.58.0/'
mutate "checkout 沒取完整歷史" '/fetch-depth: 0/d'
mutate "checkout 沒取 tag" '/fetch-tags: true/d'
mutate "拿掉 archive 後的版本核對" 's/CFBundleShortVersionString/CFBundleVersion/'
mutate "拿掉版本不符的失敗訊息" 's/必須是 \$beta_version/必須是 x/'
mutate "改寫專案檔版本號" '$a\
          sed -i "" s/0.58.0/0.58.7/ src\/App\/Purrdr.xcodeproj\/project.pbxproj'

# Beta App(ADR-0035):識別與簽章都是 Beta 的。
mutate "archive 改回正式 scheme" 's/-scheme "Purrdr Beta"/-scheme Purrdr/'
mutate "archive 改回 Release 設定" 's/-configuration Beta/-configuration Release/'
mutate "Beta bundle id 改成正式 id" 's/beta_bundle_id="com\.raychiu\.purrdr\.beta"/beta_bundle_id="com.raychiu.purrdr"/'
mutate "Beta App Group 改成正式的" 's/beta_app_group="group\.com\.raychiu\.purrdr\.beta"/beta_app_group="group.com.raychiu.purrdr"/'
mutate "Beta URL scheme 改成 purrdr" 's/beta_url_scheme="purrdr-beta"/beta_url_scheme="purrdr"/'
mutate "拿掉 bundle id 核對" 's/archive 的 CFBundleIdentifier 是/archive 的 X 是/'
mutate "拿掉 URL scheme 核對" 's/CFBundleURLTypes:0:CFBundleURLSchemes:0/CFBundleURLTypes:0:Foo/'
mutate "拿掉擴充 bundle id 核對" 's/Beta App 的擴充必須是/擴充是/'
mutate "不展開 entitlements 的 App Group 變數" 's/sed "s\/\\$(PURRDR_APP_GROUP)/sed "s\/XX(PURRDR_APP_GROUP)/'
mutate "App Group 檢查改用正式值" 's/"\$app_group" != "\$beta_app_group"/"$app_group" != "group.com.raychiu.purrdr"/'
mutate "TestFlight 等待指向正式 bundle id" 's/--bundle-id "\$beta_bundle_id"/--bundle-id com.raychiu.purrdr/'

# 匯出與上傳的逾時重試、重跑時沿用 archive。
mutate "上傳不經逾時重試" 's/export_with_retry upload \\/xcodebuild -exportArchive \\/'
mutate "簽章檢查匯出不經逾時重試" 's/export_with_retry check \\/xcodebuild -exportArchive \\/'
mutate "拿掉重跑時取回 archive" 's/actions\/download-artifact@/actions\/noop@/'
mutate "沿用 archive 時仍重新編譯" "s/steps\.reuse\.outputs\.reused != 'true'/true/"
mutate "不保存 archive" 's/PurrdrBeta-archive-\${{ github.run_id }}/x/'

# 舊的 testflight.yml 不能留著(它會在版號變動時出 production 設定的 build)。
expect_fail "舊的 testflight.yml 已移除" test -e .github/workflows/testflight.yml

# 反向:正式 workflow 不能被 beta 守門誤判通過。
expect_fail "正式 workflow 不是 beta workflow" check .github/workflows/testflight-production.yml


# 發版守門四條不變式(#1391,scripts/workflow-guards.sh):每條各有 mutation,先紅後綠。
# 1. 每個 job 都建 github.sha
mutate "checkout 指定 ref" '/uses: actions\/checkout/a\
        with:\
          ref: refs/heads/other'
mutate "步驟裡切換 commit" '$a\
          git checkout origin/other'
# 2. 關鍵步驟不得容錯(允許清單以外)
mutate "關鍵步驟加 continue-on-error" 's/^      - name: 工具鏈版本/&\
        continue-on-error: true/'
mutate "job 層加 continue-on-error" 's/^    environment: testflight/&\
    continue-on-error: true/'
mutate "上傳後等待加 || true" '/ruby scripts\/wait-for-testflight\.rb/s/$/ || true/'
mutate "指令加 || :" 's/run: xcodebuild -version/run: xcodebuild -version || :/'
mutate "指令加 || exit 0" 's/run: xcodebuild -version/run: xcodebuild -version || exit 0/'
# 3. 機密只出現在用到它的那一步的 env
mutate "機密放在 job 層 env" '/^    environment: testflight/a\
    env:\
      LEAK: ${{ secrets.ASC_PRIVATE_KEY }}'
mutate "機密放在 workflow 層 env" 's/^permissions:/env:\
  LEAK: ${{ secrets.ASC_PRIVATE_KEY }}\
permissions:/'
mutate "機密放進沒用到它的步驟 env" 's/^      - name: 工具鏈版本/&\
        env:\
          UNUSED_SECRET: ${{ secrets.ASC_PRIVATE_KEY }}/'
mutate "secrets: inherit" 's/^    uses: \.\/\.github\/workflows\/ci\.yml/&\
    secrets: inherit/'
# 4. concurrency
mutate "job 層另設 concurrency" 's/^    environment: testflight/&\
    concurrency: other/'
mutate "cancel-in-progress 改 true" 's/cancel-in-progress: false/cancel-in-progress: true/'
mutate "beta 的 group 改成正式的" 's/^  group: testflight-beta/  group: testflight-production/'
mutate "beta 沒有自己的 group" 's/^  group: testflight-beta/  group: testflight/'

exit "$fail"
