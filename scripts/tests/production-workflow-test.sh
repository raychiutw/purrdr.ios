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
mutate "preflight 沒取完整歷史" '/fetch-depth: 0/d'
mutate "preflight 沒取 tag" '/fetch-tags: true/d'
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
export PURRDR_SKIP_RELEASE_LOOKUP=1 PURRDR_SKIP_BETA_ORDER=1
expect_ok "preflight:目前版本有 CHANGELOG 段落" sh scripts/production-preflight.sh
printf '# Changelog\n\n## 0.0.1\n\n- 舊的\n' > "$work/CHANGELOG.md"
expect_fail "mutation:CHANGELOG 沒有這個版本($version)" env PURRDR_CHANGELOG="$work/CHANGELOG.md" sh scripts/production-preflight.sh

# preflight:正式版必須大於或等於 beta 版本號(#1207);這個 repo 的 tag 可能不全(淺層 clone),所以用暫存 repo 驗證。
order="$work/order"; mkdir -p "$order"
( cd "$order" && git init -q -b master . && git config user.email t@t && git config user.name t && git config commit.gpgsign false
  git commit -q --allow-empty -m a && git tag v0.58.0 && git commit -q --allow-empty -m b && git commit -q --allow-empty -m c )
beta="$(cd "$order" && sh "$OLDPWD/scripts/beta-version.sh")"
check_formal() { ( cd "$order" && sh "$OLDPWD/scripts/beta-version.sh" check-formal "$1" HEAD ); }
expect_ok "preflight:下一個 minor($beta 之後的 0.59.0)通過" check_formal 0.59.0
expect_ok "preflight:熱修版本號大於 beta 通過" check_formal 0.58.3
expect_ok "preflight:版本號等於 beta($beta)通過(發新版時 beta 就是該版本)" check_formal "$beta"
expect_fail "mutation:熱修版本號小於 beta" check_formal 0.58.1
expect_ok "preflight 有呼叫 beta 版本號比對" grep -q 'beta-version.sh check-formal' scripts/production-preflight.sh
grep -v 'beta-version.sh check-formal' scripts/production-preflight.sh > "$work/preflight.sh"
expect_fail "mutation:preflight 少了 beta 版本號比對" grep -q 'beta-version.sh check-formal' "$work/preflight.sh"

exit "$fail"
