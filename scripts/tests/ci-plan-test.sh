#!/usr/bin/env bash
# scripts/ci-plan.sh 的測試:在暫存 repo 做出 PR 的合併 commit,驗證哪些 Mac 檢查可以略過。
# 守住的規則:只有往 integration/** 的 PR 可以略過;往 master 的 PR、發版流程與任何不確定的情況都全跑。
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
set -eu
cd "$(dirname "$0")/../.."
. scripts/tests/mutation-helper.sh
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail=0
bad() { echo "FAIL: $1"; fail=1; }

repo="$work/repo"
mkdir -p "$repo/scripts"
cp scripts/ci-plan.sh scripts/verify.sh "$repo/scripts/"
g() { git -C "$repo" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
g init -q
g symbolic-ref HEAD refs/heads/base
mkdir -p "$repo/src/PurrdrCore"
echo a > "$repo/src/PurrdrCore/Old.swift"
g add -A; g commit -qm base
root="$(g rev-parse HEAD)"

# merge_of <檔案…>:HEAD 停在「基準分支合併一個改了這些檔案的 PR」;基準分支另有自己的新 commit(改 src),不能算進 PR。
merge_of() {
  g checkout -q -f -B base "$root"; g checkout -q -B pr
  for f in "$@"; do mkdir -p "$repo/$(dirname "$f")"; echo x >> "$repo/$f"; done
  g add -A; g commit -q --allow-empty -m pr
  g checkout -q base; mkdir -p "$repo/src/App"; echo y > "$repo/src/App/Base.swift"; g add -A; g commit -qm other
  g merge -q --no-ff pr -m merge
}
# 印出「swift-test package-ios app-build」三個值。
plan() { # <事件> <PR 的目標分支>
  EVENT_NAME="$1" BASE_REF="$2" bash "$repo/scripts/ci-plan.sh" 2>/dev/null > "$work/out" || { echo "結束碼 $?"; return; }
  [ "$(cut -d= -f1 "$work/out" | tr '\n' ' ')" = "swift-test package-ios app-build " ] || { echo "輸出的鍵不對"; return; }
  cut -d= -f2 "$work/out" | tr '\n' ' ' | sed 's/ $//'
}
expect() { # <名稱> <期望> <事件> <目標分支>
  got="$(plan "$3" "$4")"
  [ "$got" = "$2" ] || echo "$1:期望「${2}」得到「${got}」"
  # mutation 只要知道有沒有被抓到,第一個不符就停(cases 在子 shell 裡跑)。
  [ "$got" = "$2" ] || [ -z "${first_only:-}" ] || exit 0
}
all="true true true"

cases() {
  # 往整合分支:依檔案決定(檔案|swift-test package-ios app-build)
  while IFS='|' read -r files want; do
    # shellcheck disable=SC2086
    merge_of $files
    expect "往整合分支,改 $files" "$want" pull_request integration/x
  done <<'EOF'
GLOSSARY.md README.md|false false false
docs/a.md|true false false
tests/PurrdrUITests/A.swift|true false false
tests/PurrdrCoreTests/A.swift|true false false
tests/PurrdrTestSupport/A.swift|true true false
vendor/purrdr-host/VERSION|true true false
src/PurrdrFeatures/A.swift|true true true
src/PurrdrCore/A.swift docs/a.md|true true true
src/App/Purrdr/A.swift|true true true
Package.swift|true true true
docs/a.md .github/workflows/x.yml|true true true
docs/a.md scripts/x.sh|true true true
unknown.txt|true true true
EOF
  # 同一個改動,只要不是往整合分支的 PR 就全跑。
  merge_of docs/a.md
  expect "往 master 的 PR" "$all" pull_request master
  expect "名稱像整合分支但不是" "$all" pull_request my-integration/x
  expect "beta 發版(push)呼叫" "$all" push ""
  expect "正式發版(手動)呼叫" "$all" workflow_dispatch ""
  expect "事件是 push 卻帶目標分支" "$all" push integration/x
  expect "沒有給事件" "$all" "" ""
  # 不確定就全跑:沒有差異、不是合併 commit、判斷失敗。
  merge_of
  expect "沒有差異" "$all" pull_request integration/x
  merge_of docs/a.md; g checkout -q pr
  expect "不是合併 commit" "$all" pull_request integration/x
  # 刪除與改名的來源也要算。
  merge_of docs/a.md; g checkout -q -B pr "$root"; mkdir -p "$repo/docs"; g mv src/PurrdrCore/Old.swift docs/moved.md; g commit -qm mv
  g checkout -q base; g reset -q --hard "$root"; g merge -q --no-ff pr -m merge
  expect "從 src 改名出去" "$all" pull_request integration/x
  merge_of docs/a.md; mv "$repo/scripts/verify.sh" "$work/verify.keep"
  expect "讀不到規則" "$all" pull_request integration/x
  printf '#!/bin/sh\nprintf "swift-test\\tx\\n"; exit 1\n' > "$repo/scripts/verify.sh"
  expect "規則執行失敗" "$all" pull_request integration/x
  cp "$work/verify.keep" "$repo/scripts/verify.sh"
}
out="$(cases)"
[ -z "$out" ] || bad "$out"

# mutation:改壞的版本都要被抓到。
mut() {
  sed_mutation "$1" "$2" scripts/ci-plan.sh "$work/mut.sh" || return 0
  keep="$root"
  g checkout -q -f -B mutant "$root"; cp "$work/mut.sh" "$repo/scripts/ci-plan.sh"; g commit -qam mut; root="$(g rev-parse HEAD)"
  [ -n "$(first_only=1; cases)" ] || bad "mutation 沒被擋下:$1"
  root="$keep"
}
mut "往 master 也略過" 's/integration\/\*) ;;/integration\/*|master) ;;/'
mut "發版呼叫也略過" 's/= pull_request \]/!= "" ]/'
mut "只比對名稱片段" 's/^  integration\/\*)/  *integration\/*)/'
mut "改 CI 不全跑" 's/(\\.github|scripts)/(NOPE)/'
mut "不看合併 commit" 's/^git rev-parse .*HEAD^2.*/:/'
mut "改名的來源不算" 's/ --no-renames//'

[ "$fail" -eq 0 ] && echo "ci-plan: 全部通過"
exit "$fail"
