#!/usr/bin/env bash
# CI 的 Mac 檢查哪些可以略過:印出 swift-test、package-ios、app-build 三行「檢查=true|false」(給 $GITHUB_OUTPUT),原因印到 stderr。
# 「改了什麼要跑什麼」的規則只寫在 scripts/verify.sh,這裡只決定 CI 能不能套用它。
#
# 只有往 integration/** 的 PR 可以略過;其餘一律全跑:
#   - 往 master 的 PR:必要檢查要代表全部都跑過,發版也以「PR head 的 CI 成功過」判斷能不能部署。整合分支最後往 master 時會補跑全部。
#   - 發版 workflow 呼叫(事件不是 pull_request)。
#   - 改到 CI 或腳本(.github/、scripts/),或有任何不確定(不是合併 commit、沒有差異、規則執行失敗)。
# 環境變數:EVENT_NAME(github.event_name)、BASE_REF(github.base_ref)。HEAD 要是 PR 的合併 commit,且取得到它的 parent。
set -euo pipefail

full() {
  echo "Mac 檢查全跑:$1" >&2
  printf '%s=true\n' swift-test package-ios app-build
  exit 0
}

[ "${EVENT_NAME:-}" = pull_request ] || full "不是 PR"
case "${BASE_REF:-}" in
  integration/*) ;;
  *) full "不是往整合分支的 PR" ;;
esac

cd "$(dirname "$0")/.."
git rev-parse -q --verify 'HEAD^2' > /dev/null || full "HEAD 不是 PR 的合併 commit"
files="$(git -c core.quotePath=false diff --name-only --no-renames 'HEAD^1' HEAD --)" || full "讀不到差異"
[ -n "$files" ] || full "沒有差異"
if grep -qE '^(\.github|scripts)/' <<< "$files"; then full "改到 CI 或腳本"; fi
planned="$(bash scripts/verify.sh --plan --ci <<< "$files")" || full "規則執行失敗"

echo "依改動決定(沒列出的略過):" >&2
echo "${planned:-  (都不用跑)}" >&2
for check in swift-test package-ios app-build; do
  if grep -q "^$check	" <<< "$planned"; then echo "$check=true"; else echo "$check=false"; fi
done
