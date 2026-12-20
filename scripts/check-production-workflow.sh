#!/bin/sh
# 守住正式 build workflow 的結構(#911、ADR-0026);CI 的 app-environment job 與本機都能跑。
# 用法:scripts/check-production-workflow.sh [workflow 路徑]
# 這些都是「少了就會讓上架版出事」的條件。
set -eu
cd "$(dirname "$0")/.."
file="${1:-.github/workflows/testflight-production.yml}"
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

need "workflow_dispatch 手動觸發" '^  workflow_dispatch:'
forbid "push／pull_request／schedule 自動觸發" '^  (push|pull_request|schedule|workflow_run):'
forbid "覆寫成 beta 或 stage 的建置設定" 'PURRDR_(APP_ENVIRONMENT|BACKEND_URL)|beta-settings'
need_cmd "archive 後掃描不含 stage 網址" 'scripts/scan-archive-for-stage\.sh "\$archive_path"'
need_cmd "發版前檢查" 'scripts/production-preflight\.sh'
forbid "Beta App 的識別(Purrdr Beta scheme、Beta 設定、.beta bundle id、purrdr-beta scheme;ADR-0035)" 'Purrdr Beta|-configuration Beta|com\.raychiu\.purrdr\.beta|purrdr-beta|group\.com\.raychiu\.purrdr\.beta'
need_cmd "正式 App 的 scheme" '-scheme Purrdr \\'
need_cmd "Release 設定" '-configuration Release'
need_cmd "TestFlight 等待指向正式 bundle id(精確比對,不是 Beta 的前綴)" '--bundle-id com\.raychiu\.purrdr \\'
need_cmd "正式 App Group 簽 entitlements" 'group\.com\.raychiu\.purrdr/g'
need_cmd "build 號用 GITHUB_RUN_ID" 'CURRENT_PROJECT_VERSION="\$GITHUB_RUN_ID"'
need "只在 master 上傳" "github\.ref == 'refs/heads/master'"
need_cmd "上傳等 TestFlight 可測試" 'wait-for-testflight\.rb'
need_cmd "建立 GitHub Release" 'gh release create'
# CI 已通過要以 PR head 查(#1177):ci.yml 只在 pull_request 觸發,記的 head_sha 是 PR head,不是合併 commit。
need_cmd "取合併 commit 的第二個 parent(PR head)" 'parents\[1\]\.sha'
need_cmd "查 pull_request 事件的 ci.yml 成功 run" 'head_sha=\$head&event=pull_request&status=success'
forbid "用合併 commit 的 SHA 查 CI" 'head_sha=\$SHA'
need "CI 未通過時仍跑 CI 的退路" "needs\\.check\\.outputs\\.tested != 'true'"
need_cmd "上傳經逾時重試" 'scripts/export-with-retry\.sh upload \\'
need_cmd "簽章檢查匯出經逾時重試" 'scripts/export-with-retry\.sh check \\'
forbid "不經重試的 exportArchive(向 Apple 連線逾時會讓整個 build 白做)" 'xcodebuild -exportArchive \\$'
need "重跑時取回先前的 archive" 'actions/download-artifact@'
need "有沿用 archive 時略過編譯" "steps\\.reuse\\.outputs\\.reused != 'true'"
need "保存 archive 供重跑" 'Purrdr-archive-\$\{\{ github\.run_id \}\}'
need_with "重跑時 dSYM 覆寫同名 artifact(否則 409,整個 deploy 變紅、不建 Release)" "上傳 dSYM" overwrite true
need_with "重跑時 archive 覆寫同名 artifact" "上傳 archive" overwrite true
# 沿用的 archive 也要掃描:「解開先前的 archive」與「Archive」兩步實際執行的指令都要有 stage 掃描。
for step in "解開先前的 archive" "Archive"; do
  if ! ruby scripts/workflow-guards.rb "$file" --print-commands-json | ruby -rjson -e 'j=JSON.parse(STDIN.read); s=j.fetch("jobs").values.flatten.find { |x| x["name"] == ARGV[0] }; exit(s && s["commands"].to_s.match?(/^ *scripts\/scan-archive-for-stage\.sh /) ? 0 : 1)' "$step"; then
    echo "$file 缺少:「$step」要跑 stage 掃描" >&2; fail=1
  fi
done

# 掃描必須在匯出與上傳之前。
scan_line="$(printf '%s\n' "$cmds" | grep -nE '^ *scripts/scan-archive-for-stage\.sh '  | head -1 | cut -d: -f1 || true)"
export_line="$(printf '%s\n' "$cmds" | grep -nE 'scripts/export-with-retry\.sh |xcodebuild -exportArchive'  | head -1 | cut -d: -f1 || true)"
if [ -z "$scan_line" ] || [ -z "$export_line" ] || [ "$scan_line" -ge "$export_line" ]; then
  echo "$file:stage 掃描要排在 exportArchive 之前" >&2
  fail=1
fi

# 發版守門結構式不變式(#1391):鎖 commit、不容錯、機密只在步驟 env、concurrency 分開。
# 以 YAML 語法樹判斷(scripts/workflow-guards.rb,不靠縮排或 pattern 黑名單)。
# if 允許清單(每行附理由):scripts/workflow-tolerated/common-if.tsv(兩邊共用)加 production-if.tsv(獨有);不在清單的步驟與 job 條件(含 if: false)一律擋(#1396)。
# 容錯允許清單(每行附理由):scripts/workflow-tolerated/common.tsv(兩邊共用)加 production.tsv(獨有)(`|| true` 只在讀 entitlements 的行)。
# continue-on-error 只放行重跑沿用 archive 的 3 步(與 beta 相同,值必須是 true;沿用失敗就重新 archive)。
if ! ruby scripts/workflow-guards.rb "$file" --group testflight-production --tolerated scripts/workflow-tolerated/common.tsv --tolerated scripts/workflow-tolerated/production.tsv --allowed-if scripts/workflow-tolerated/common-if.tsv --allowed-if scripts/workflow-tolerated/production-if.tsv \
  --tolerate-step "取回先前的 archive(重跑時)" --tolerate-step "保存 archive(重跑時可略過編譯)" --tolerate-step "上傳 archive"; then
  fail=1
fi
# beta(testflight-beta)與正式不共用 group,等待中的正式 build 才不會被 beta 取代。
exit "$fail"
