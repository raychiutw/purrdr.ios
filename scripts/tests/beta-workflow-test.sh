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
mutate "加上 GitHub Release" '$a\
          gh release create v1'
mutate "build 號不是 run id" 's/CURRENT_PROJECT_VERSION="\$GITHUB_RUN_ID"/CURRENT_PROJECT_VERSION=1/'
mutate "拿掉 beta 環境檢查" '/PurrdrAppEnvironment/d'
mutate "拿掉等 TestFlight 可測試" 's/wait-for-testflight\.rb/true/'
mutate "拿掉 entitlements 檢查" '/匯出的 App entitlements 不對/d'
mutate "拿掉 dSYM 保留" 's/actions\/upload-artifact/actions\/noop/'
mutate "只在 master 上傳的條件拿掉" "s/github\.ref == 'refs\/heads\/master'/true/"
mutate "混進正式 build 的 stage 掃描" 's/CODE_SIGNING_ALLOWED=NO/CODE_SIGNING_ALLOWED=NO scripts\/scan-archive-for-stage.sh/'

# 舊的 testflight.yml 不能留著(它會在版號變動時出 production 設定的 build)。
expect_fail "舊的 testflight.yml 已移除" test -e .github/workflows/testflight.yml

# 反向:正式 workflow 不能被 beta 守門誤判通過。
expect_fail "正式 workflow 不是 beta workflow" check .github/workflows/testflight-production.yml

exit "$fail"
