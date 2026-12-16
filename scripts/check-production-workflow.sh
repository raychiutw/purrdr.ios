#!/bin/sh
# 守住正式 build workflow 的結構(#911、ADR-0026);CI 的 app-environment job 與本機都能跑。
# 用法:scripts/check-production-workflow.sh [workflow 路徑]
# 這些都是「少了就會讓上架版出事」的條件。
set -eu
cd "$(dirname "$0")/.."
file="${1:-.github/workflows/testflight-production.yml}"
fail=0
. scripts/workflow-guards.sh
need() { # 說明 pattern
  if ! grep -qE -- "$2" "$file"; then echo "$file 缺少:$1" >&2; fail=1; fi
}
forbid() { # 說明 pattern
  if grep -qE -- "$2" "$file"; then echo "$file 不可以有:$1" >&2; fail=1; fi
}

need "workflow_dispatch 手動觸發" '^  workflow_dispatch:'
forbid "push／pull_request／schedule 自動觸發" '^  (push|pull_request|schedule|workflow_run):'
forbid "覆寫成 beta 或 stage 的建置設定" 'PURRDR_(APP_ENVIRONMENT|BACKEND_URL)|beta-settings'
need "archive 後掃描不含 stage 網址" 'scripts/scan-archive-for-stage\.sh "\$archive_path"'
need "發版前檢查" 'scripts/production-preflight\.sh'
forbid "Beta App 的識別(Purrdr Beta scheme、Beta 設定、.beta bundle id、purrdr-beta scheme;ADR-0035)" 'Purrdr Beta|-configuration Beta|com\.raychiu\.purrdr\.beta|purrdr-beta|group\.com\.raychiu\.purrdr\.beta'
need "正式 App 的 scheme" '-scheme Purrdr \\'
need "Release 設定" '-configuration Release'
need "TestFlight 等待指向正式 bundle id(精確比對,不是 Beta 的前綴)" '--bundle-id com\.raychiu\.purrdr \\'
need "正式 App Group 簽 entitlements" 'group\.com\.raychiu\.purrdr/g'
need "build 號用 GITHUB_RUN_ID" 'CURRENT_PROJECT_VERSION="\$GITHUB_RUN_ID"'
need "只在 master 上傳" "github\.ref == 'refs/heads/master'"
need "上傳等 TestFlight 可測試" 'wait-for-testflight\.rb'
need "建立 GitHub Release" 'gh release create'
# CI 已通過要以 PR head 查(#1177):ci.yml 只在 pull_request 觸發,記的 head_sha 是 PR head,不是合併 commit。
need "取合併 commit 的第二個 parent(PR head)" 'parents\[1\]\.sha'
need "查 pull_request 事件的 ci.yml 成功 run" 'head_sha=\$head&event=pull_request&status=success'
forbid "用合併 commit 的 SHA 查 CI" 'head_sha=\$SHA'
need "CI 未通過時仍跑 CI 的退路" "needs\\.check\\.outputs\\.tested != 'true'"

# 掃描必須在匯出與上傳之前。
scan_line="$(grep -nE '^ +scripts/scan-archive-for-stage\.sh ' "$file" | head -1 | cut -d: -f1 || true)"
export_line="$(grep -n 'xcodebuild -exportArchive' "$file" | head -1 | cut -d: -f1 || true)"
if [ -z "$scan_line" ] || [ -z "$export_line" ] || [ "$scan_line" -ge "$export_line" ]; then
  echo "$file:stage 掃描要排在 exportArchive 之前" >&2
  fail=1
fi

# 發版守門四條不變式(#1391,函式在 scripts/workflow-guards.sh)。
# 容錯允許清單:沒有任何步驟可以 continue-on-error。
#   `|| true` 只在 PlistBuddy 讀 entitlements 與 codesign 匯出 entitlements 的那幾行:讀不到得到空字串,
#   後面緊接著逐項比對期望值,空值一律失敗,所以不是吞錯。
TOLERATED_STEPS=''
TOLERATED_LINES="PlistBuddy -c 'Print :|codesign -d --entitlements"
guard_pins_commit "$file" || fail=1
guard_no_error_tolerance "$file" || fail=1
guard_secrets_step_scoped "$file" || fail=1
guard_concurrency "$file" testflight-production || fail=1
# beta 與正式 build 的 concurrency 不可共用(否則等待中的正式 build 會被 beta 取代):
# 正式 build 的 group 固定是 testflight-production,beta 的是 testflight-beta(check-beta-workflow.sh)。
exit "$fail"
