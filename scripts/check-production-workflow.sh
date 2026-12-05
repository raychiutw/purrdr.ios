#!/bin/sh
# 守住正式 build workflow 的結構(#911、ADR-0026);CI 的 app-environment job 與本機都能跑。
# 用法:scripts/check-production-workflow.sh [workflow 路徑]
# 這些都是「少了就會讓上架版出事」的條件。
set -eu
cd "$(dirname "$0")/.."
file="${1:-.github/workflows/testflight-production.yml}"
fail=0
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
need "build 號用 GITHUB_RUN_ID" 'CURRENT_PROJECT_VERSION="\$GITHUB_RUN_ID"'
need "只在 master 上傳" "github\.ref == 'refs/heads/master'"
need "上傳等 TestFlight 可測試" 'wait-for-testflight\.rb'
need "建立 GitHub Release" 'gh release create'

# 掃描必須在匯出與上傳之前。
scan_line="$(grep -nE '^ +scripts/scan-archive-for-stage\.sh ' "$file" | head -1 | cut -d: -f1 || true)"
export_line="$(grep -n 'xcodebuild -exportArchive' "$file" | head -1 | cut -d: -f1 || true)"
if [ -z "$scan_line" ] || [ -z "$export_line" ] || [ "$scan_line" -ge "$export_line" ]; then
  echo "$file:stage 掃描要排在 exportArchive 之前" >&2
  fail=1
fi
exit "$fail"
