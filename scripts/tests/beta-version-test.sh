#!/bin/sh
# scripts/beta-version.sh 的測試(#1207):在暫存 repo 造出各種歷史。sh scripts/tests/beta-version-test.sh
set -u
script="$(cd "$(dirname "$0")/.." && pwd)/beta-version.sh"
fail=0
pass() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else bad "$1(預期 $3,實得 $2)"; fi; }
expect_fail() { name="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$name(預期失敗卻通過)"; else pass "$name"; fi; }

work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
cd "$work" && git init -q -b master repo && cd repo
git config user.email t@t; git config user.name t; git config commit.gpgsign false
c() { git commit -q --allow-empty -m "$1"; }
ver() { sh "$script" "$@"; }

c root
expect_fail "沒有 tag 報錯" ver
git tag v0.57.0; c a; git tag v0.58.0
eq "tag 當下是 +0" "$(ver)" "0.58.0"
c p1; eq "tag 之後 1 次" "$(ver)" "0.58.1"
c p2; c p3; c p4; c p5; c p6; c p7
eq "tag 之後 7 次" "$(ver)" "0.58.7"
eq "指定較早的 commit(tag 之後 1 次)" "$(ver HEAD~6)" "0.58.1"
eq "同一個 commit 重算相同" "$(ver)" "$(ver)"

# 非 first-parent:feature branch 上的 3 個 commit 併入後,master 只多 1 個 merge commit。
git checkout -q -b feature; c f1; c f2; c f3; git checkout -q master
git merge -q --no-ff feature -m "merge feature"
eq "merge 進來的分支 commit 不重複計算" "$(ver)" "0.58.8"

# tag 前進後重算。
git tag v0.59.0; eq "新 tag 當下" "$(ver)" "0.59.0"
c q1; eq "新 tag 之後 1 次" "$(ver)" "0.59.1"
eq "較早的 commit 仍用當時的 tag" "$(ver HEAD~2)" "0.58.7"

# 熱修:舊 minor 的 tag 只在第二個 parent 那條線上(不是 master first-parent 的祖先線)。
git checkout -q -b hotfix v0.58.0; c h1; git tag v0.58.9; git checkout -q master
git merge -q --no-ff hotfix -m "merge hotfix"
eq "最新 tag 取版本最大者(0.59.0 > 0.58.9)" "$(ver)" "0.59.2"

# 非正式版 tag 不算;不是祖先的 tag 不算。
git tag v0.99.0-rc1; git tag beta-1
eq "忽略非 x.y.z 的 tag" "$(ver)" "0.59.2"
git checkout -q -b other v0.57.0; c o1; git tag v9.9.9; git checkout -q master
eq "不是祖先的 tag 不算" "$(ver)" "0.59.2"
expect_fail "不存在的 commit 報錯" ver nonexistent

# 輸出格式:三段純數字(App Store Connect 的 CFBundleShortVersionString)。
if ver | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$'; then pass "格式 x.y.z"; else bad "格式 x.y.z"; fi

# greater
g() { sh "$script" greater "$@"; }
g 0.59.0 0.58.7 && pass "0.59.0 > 0.58.7" || bad "0.59.0 > 0.58.7"
g 0.58.10 0.58.9 && pass "數字比較(10 > 9)" || bad "數字比較(10 > 9)"
expect_fail "相等不算大於" g 0.58.1 0.58.1
expect_fail "0.58.1 不大於 0.58.7" g 0.58.1 0.58.7
expect_fail "格式不對報錯" g 0.58 0.57.0
exit "$fail"
