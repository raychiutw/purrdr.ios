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

exit "$fail"
