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

. scripts/tests/mutation-helper.sh
mutate() { name="$1"; script="$2"; sed_mutation "mutation:$name" "$script" "$wf" "$work/m.yml" && expect_fail "mutation:$name" check "$work/m.yml"; }
mutate "拿掉 stage 掃描" '/scan-archive-for-stage\.sh/d'
mutate "拿掉手動觸發" 's/^  workflow_dispatch:/  workflow_call:/'
mutate "加上 push 觸發" 's/^  workflow_dispatch:/  push:\
  workflow_dispatch:/'
mutate "覆寫成 beta" 's/CODE_SIGNING_ALLOWED=NO/PURRDR_APP_ENVIRONMENT=beta CODE_SIGNING_ALLOWED=NO/'
mutate "build 號不是 run id" 's/CURRENT_PROJECT_VERSION="\$GITHUB_RUN_ID"/CURRENT_PROJECT_VERSION=1/'
mutate "拿掉發版前檢查" '/production-preflight\.sh/d'
mutate "拿掉建立 Release" 's/gh release create/echo skip/'

# 匯出與上傳的逾時重試、重跑時沿用 archive(#1372,與 beta 相同)。
mutate "上傳不經逾時重試" 's/scripts\/export-with-retry.sh upload \\/xcodebuild -exportArchive \\/'
mutate "簽章檢查匯出不經逾時重試" 's/scripts\/export-with-retry.sh check \\/xcodebuild -exportArchive \\/'
mutate "拿掉重跑時取回 archive" 's/actions\/download-artifact@/actions\/noop@/'
mutate "沿用 archive 時仍重新編譯" "s/steps\.reuse\.outputs\.reused != 'true'/true/"
mutate "不保存 archive" 's/Purrdr-archive-\${{ github.run_id }}/x/'
mutate "dSYM 上傳不覆寫" '/name: Purrdr-dSYMs-/,/overwrite: true/{/overwrite: true/d;}'
mutate "archive 上傳不覆寫" '/name: Purrdr-archive-\${{ github.run_id }}/,/overwrite: true/{/overwrite: true/d;}'
mutate "沿用 archive 時不重新掃描" '/scan-archive-for-stage\.sh "\$RUNNER_TEMP\/Purrdr\.xcarchive"/d'
mutate "其他步驟也 continue-on-error" 's/^      - name: 壓縮 dSYM/      - name: 壓縮 dSYM\
        continue-on-error: true/'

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


# 發版守門結構式不變式(#1391,scripts/workflow-guards.rb;mutation 清單在 scripts/tests/workflow-guard-mutations.sh)。
guard_only() { ruby scripts/workflow-guards.rb "$1" --group testflight-production --tolerated "${COMMON_TSV:-scripts/workflow-tolerated/common.tsv}" --tolerated scripts/workflow-tolerated/production.tsv --allowed-if "${COMMON_IF:-scripts/workflow-tolerated/common-if.tsv}" --allowed-if scripts/workflow-tolerated/production-if.tsv \
  --tolerate-step "取回先前的 archive(重跑時)" --tolerate-step "保存 archive(重跑時可略過編譯)" --tolerate-step "上傳 archive"; }
. scripts/tests/workflow-guard-mutations.sh
workflow_guard_mutations
mutate "正式 build 與 beta 共用 group" 's/^  group: testflight-production/  group: testflight/'
mutate "正式 build 的 group 被改名" 's/^  group: testflight-production/  group: release/'
# 正式 build 的 archive 步驟不得拿到機密(第三方 build plugin 讀得到 env):機密只在匯出上傳步驟。
mutate "archive 步驟拿到機密" 's/^      - name: Archive.*$/&\
        env:\
          ASC_KEY_ID: ${{ secrets.ASC_KEY_ID }}/'

exit "$fail"
