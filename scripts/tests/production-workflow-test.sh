#!/bin/sh
# scripts/check-production-workflow.sh 與 scripts/production-preflight.sh 的守門測試(#911)。
# 每個 mutation 都要讓守門轉紅:sh scripts/tests/production-workflow-test.sh
set -u
cd "$(dirname "$0")/../.."
fail=0
pass() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }
expect_ok() { name="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$name"; else bad "$name(預期通過卻失敗)"; fi; }
expect_fail() { name="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$name(預期失敗卻通過)"; else pass "$name"; fi; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
wf=".github/workflows/testflight-production.yml"
check() { sh scripts/check-production-workflow.sh "$1"; }

expect_ok "目前的正式 workflow 通過" check "$wf"

mutate() { name="$1"; script="$2"; sed "$script" "$wf" > "$work/m.yml"; expect_fail "mutation:$name" check "$work/m.yml"; }
mutate "拿掉 stage 掃描" '/scan-archive-for-stage\.sh/d'
mutate "拿掉手動觸發" 's/^  workflow_dispatch:/  workflow_call:/'
mutate "加上 push 觸發" 's/^  workflow_dispatch:/  push:\
  workflow_dispatch:/'
mutate "覆寫成 beta" 's/CODE_SIGNING_ALLOWED=NO/PURRDR_APP_ENVIRONMENT=beta CODE_SIGNING_ALLOWED=NO/'
mutate "build 號不是 run id" 's/CURRENT_PROJECT_VERSION="\$GITHUB_RUN_ID"/CURRENT_PROJECT_VERSION=1/'
mutate "拿掉發版前檢查" '/production-preflight\.sh/d'
mutate "拿掉建立 Release" 's/gh release create/echo skip/'

# 「CI 已通過」要以 PR head 查(#1177):ci.yml 只在 pull_request 觸發、記的是 PR head,用合併 commit 的 SHA 永遠查不到。
# 這裡的 mutation 是把 workflow 改回舊寫法(或拿掉其中一個要件),守門都要轉紅。
mutate "CI 查詢改回用合併 commit 的 SHA" 's/head_sha=\$head/head_sha=$SHA/g'
mutate "CI 查詢沒限定 pull_request 事件" 's/&event=pull_request//g'
mutate "不取合併 commit 的第二個 parent" 's/parents\[1\]\.sha/parents[0].sha/'
mutate "CI 未通過時不再重跑(拿掉退路)" "s/needs\.check\.outputs\.tested != 'true'/false/"

# 掃描排到匯出之後也要擋:刪掉原本的那行,再把掃描接到檔尾。
grep -v 'scripts/scan-archive-for-stage.sh "\$archive_path"' "$wf" > "$work/late.yml"
printf '%s\n' '          scripts/scan-archive-for-stage.sh "$archive_path"' >> "$work/late.yml"
expect_fail "mutation:掃描排在匯出之後" check "$work/late.yml"

# preflight:CHANGELOG 要有版本段落
version="$(sh scripts/marketing-version.sh HEAD)"
export PURRDR_SKIP_RELEASE_LOOKUP=1
expect_ok "preflight:目前版本有 CHANGELOG 段落" sh scripts/production-preflight.sh
printf '# Changelog\n\n## 0.0.1\n\n- 舊的\n' > "$work/CHANGELOG.md"
expect_fail "mutation:CHANGELOG 沒有這個版本($version)" env PURRDR_CHANGELOG="$work/CHANGELOG.md" sh scripts/production-preflight.sh

# preflight 不再比對 beta 版本號(ADR-0035:正式 App 與 Beta App 版本互不相干)。
# mutation:把比對加回 preflight,檢查(下面的 grep)必須轉紅。
no_beta_order() { ! grep -qE 'beta-version\.sh|BETA_ORDER' scripts/production-preflight.sh; }
expect_ok "preflight 沒有 beta 版本號比對(版本互不相干)" no_beta_order
{ cat scripts/production-preflight.sh; printf '%s\n' 'sh scripts/beta-version.sh check-formal "$version" HEAD'; } > "$work/preflight.sh"
if ! grep -qE 'beta-version\.sh|BETA_ORDER' "$work/preflight.sh"; then bad "mutation:加回比對竟然沒被偵測"; else pass "mutation:加回 beta 版本號比對會被偵測到"; fi
# 在正式 workflow 或 preflight 設定略過旗標也算殘留
expect_ok "preflight 與 workflow 沒有 PURRDR_SKIP_BETA_ORDER" sh -c '! grep -rq PURRDR_SKIP_BETA_ORDER scripts/production-preflight.sh .github/workflows/testflight-production.yml'

# 正式 build 的 workflow 不可出現 Beta App 的識別(ADR-0035):bundle id、scheme、Beta 設定。
mutate "正式 workflow 改用 Purrdr Beta scheme" 's/-scheme Purrdr \\/-scheme "Purrdr Beta" \\/'
mutate "正式 workflow 改用 Beta 設定" 's/-configuration Release/-configuration Beta/'
mutate "正式 workflow 的 TestFlight 等待改指向 Beta bundle id" 's/--bundle-id com\.raychiu\.purrdr /--bundle-id com.raychiu.purrdr.beta /'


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
mutate "正式 build 與 beta 共用 group" 's/^  group: testflight-production/  group: testflight/'
mutate "正式 build 的 group 被改名" 's/^  group: testflight-production/  group: release/'
# 正式 build 的 archive 步驟不得拿到機密(第三方 build plugin 讀得到 env):機密只在匯出上傳步驟。
mutate "archive 步驟拿到機密" 's/^      - name: Archive(.*)$/&\
        env:\
          ASC_KEY_ID: ${{ secrets.ASC_KEY_ID }}/'

exit "$fail"
