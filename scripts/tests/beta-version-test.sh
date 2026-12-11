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

# 專案版本(project.pbxproj 的 MARKETING_VERSION)與 tag 算法取較大者。
proj="src/App/Purrdr.xcodeproj/project.pbxproj"
setproj() { # 版本...(每個參數一處)
  mkdir -p "$(dirname "$proj")"; : > "$proj"
  for v in "$@"; do printf '\t\t\t\tMARKETING_VERSION = %s;\n' "$v" >> "$proj"; done
  git add "$proj"; git commit -q -m "proj $*"
}
git checkout -q -B master; git tag -d v9.9.9 >/dev/null
# 此時最近正式 tag 是 v0.59.0(含 hotfix merge 後);用全新的 repo 模擬發版情境。
cd "$work" && git init -q -b master rel && cd rel
git config user.email t@t; git config user.name t; git config commit.gpgsign false
c root; git tag v0.58.0; c m1; c m2
setproj 0.58.0 0.58.0
eq "專案版本等於 tag、之後有 commit:遞增(專案檔 commit 也算 1 次)" "$(ver)" "0.58.3"
setproj 0.59.0 0.59.0 0.59.0 0.59.0 0.59.0 0.59.0 0.59.0 0.59.0
eq "專案版本 0.59.0 大於 tag 算法(0.58.4):beta 是 0.59.0" "$(ver)" "0.59.0"
c m3; c m4; c m5; c m6
eq "tag 還是 v0.58.0、再合併多次:仍是 0.59.0" "$(ver)" "0.59.0"
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do c x$i; done
eq "tag 算法超過專案版本(0.58.24 < 0.59.0 仍 0.59.0)" "$(ver)" "0.59.0"
git tag v0.59.0
eq "正式版 tag 後:專案版本等於 tag,回到遞增起點" "$(ver)" "0.59.0"
c n1; eq "正式版之後的平常 master:遞增(專案版本不大於算法結果)" "$(ver)" "0.59.1"
c n2; eq "再一次" "$(ver)" "0.59.2"
setproj 0.59.0 0.59.1
expect_fail "專案版本 8 處不一致報錯" ver
setproj 0.59.0 0.59.0
setproj 0.59 0.59
expect_fail "專案版本不是 x.y.z 報錯" ver
setproj 0.59.0 0.59.0
eq "較早的 commit 用當時的專案版本" "$(ver HEAD~5)" "0.59.1"
# check-formal:正式版 >= beta
cf() { sh "$script" check-formal "$@"; }
git checkout -q -B rel2 v0.59.0
c r1; setproj 0.60.0 0.60.0
eq "發版 PR 合併後 beta 是 0.60.0" "$(ver)" "0.60.0"
cf 0.60.0 HEAD && pass "check-formal:正式版等於 beta 通過" || bad "check-formal:正式版等於 beta 通過"
cf 0.60.1 HEAD && pass "check-formal:正式版大於 beta 通過" || bad "check-formal:正式版大於 beta 通過"
expect_fail "check-formal:正式版低於 beta 拒絕" cf 0.59.9 HEAD
# 熱修:專案版本不大於 tag 算法結果時 beta 是遞增值,正式版低於它仍拒絕。
git checkout -q -B hot v0.59.0
c h1; c h2; setproj 0.59.0 0.59.0
eq "熱修線:beta 仍是 tag 算法(0.59.3)" "$(ver)" "0.59.3"
expect_fail "熱修版本 0.59.1 低於 beta 拒絕" cf 0.59.1 HEAD
cf 0.59.3 HEAD && pass "熱修版本等於 beta 通過" || bad "熱修版本等於 beta 通過"

# mutation:把實作改壞,對應的情境必須轉紅(證明上面的斷言不是恆真)。
c mu1; setproj 0.60.0 0.60.0
mutscript() { sed "$1" "$script" > "$work/mut.sh"; if cmp -s "$script" "$work/mut.sh"; then bad "mutation 沒有改到任何東西:$1"; fi; }
mutscript 's/if greater "\$versions" "\$computed"; then computed="\$versions"; fi/:/'
eq "mutation:只用 tag 算法(拿掉 max),不再是 0.60.0" "$(sh "$work/mut.sh")" "0.59.5"
eq "對照:未改壞的實作是 0.60.0" "$(ver)" "0.60.0"
mutscript 's/\[ "\$formal" != "\$beta" \] && //'
expect_fail "mutation:>= 改回 >,正式版等於 beta 被拒" sh "$work/mut.sh" check-formal 0.60.0 HEAD

# greater
g() { sh "$script" greater "$@"; }
g 0.59.0 0.58.7 && pass "0.59.0 > 0.58.7" || bad "0.59.0 > 0.58.7"
g 0.58.10 0.58.9 && pass "數字比較(10 > 9)" || bad "數字比較(10 > 9)"
expect_fail "相等不算大於" g 0.58.1 0.58.1
expect_fail "0.58.1 不大於 0.58.7" g 0.58.1 0.58.7
expect_fail "格式不對報錯" g 0.58 0.57.0
exit "$fail"
