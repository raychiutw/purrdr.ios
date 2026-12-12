#!/bin/sh
# beta build 的版本號(#1207、ADR-0026「beta 版本號」):建置時算出、不 commit 進 master。
#   版本號 = max(tag 算法, 專案版本)(以 x.y.z 數字比較):
#     tag 算法:最近一個正式版 tag(v<x.y.z>,必須是該 commit 的祖先)的 x.y.(z + N),
#       N = 該 tag 之後、該 commit 沿 first-parent 的 commit 數(master 上等於 tag 之後合併的 PR 數)。
#     專案版本:該 commit 的 project.pbxproj 的 MARKETING_VERSION(12 處(含 Beta 設定)必須一致,不一致就失敗)。
#   所以發版 PR 已把專案版本遞增到新版、tag 還停在舊版時,beta 就是新版本號(例:專案 0.59.0、tag v0.58.0 → 0.59.0);
#   兩個正式版之間專案版本不大於 tag 算法結果,維持每次合併遞增。同一個版本號可有多個 build(build 號是 GITHUB_RUN_ID)。
#   該 commit 沒有專案檔(測試用的暫存 repo)時只用 tag 算法。
# 用法:
#   scripts/beta-version.sh [commit]           印出 beta 版本號(預設 HEAD);在要算的 repo 裡執行
#   scripts/beta-version.sh greater A B        A 的 x.y.z 嚴格大於 B 時 exit 0,否則 exit 1
#   scripts/beta-version.sh check-formal <版本> [commit]   正式版版本號必須大於或等於該 commit 的 beta 版本號(正式 build 的 preflight 用)
# 找不到正式版 tag 就失敗(beta workflow 的 checkout 要有 fetch-depth: 0,否則拿不到 tag 與歷史)。
# 結果是 App Store Connect 接受的 x.y.z 三段純數字(CFBundleShortVersionString);
# 同一個 commit 重算得到同一個值,tag 前進後從新 tag 重算。
set -eu

greater() { # A B:A > B
  a="$1"; b="$2"
  for v in "$a" "$b"; do
    printf '%s\n' "$v" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$' || { echo "不是 x.y.z 版本號:$v" >&2; return 2; }
  done
  [ "$a" != "$b" ] && [ "$(printf '%s\n%s\n' "$a" "$b" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)" = "$a" ]
}

if [ "${1:-}" = "greater" ]; then
  greater "${2:?用法:$0 greater A B}" "${3:?用法:$0 greater A B}"
  exit $?
fi

if [ "${1:-}" = "check-formal" ]; then
  formal="${2:?用法:$0 check-formal <版本> [commit]}"
  beta="$(sh "$0" "${3:-HEAD}")"
  if [ "$formal" != "$beta" ] && ! greater "$formal" "$beta"; then
    echo "正式版 $formal 低於這個 commit 的 beta 版本號 $beta:TestFlight 上已有 $beta 的 beta build,同一個 App 不應再送較低的版本;把版本號改成 $beta 或更高(例如熱修用 patch 往上加)" >&2
    exit 1
  fi
  exit 0
fi

commit="${1:-HEAD}"
git rev-parse --verify --quiet "$commit^{commit}" >/dev/null || { echo "找不到 commit:$commit" >&2; exit 1; }

tag="$(git tag --merged "$commit" -l 'v[0-9]*.[0-9]*.[0-9]*' \
  | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' \
  | sort -t. -k1.2,1n -k2,2n -k3,3n | tail -1 || true)"
if [ -z "$tag" ]; then
  echo "$commit 之前沒有正式版 tag(v<x.y.z>):算不出 beta 版本號;checkout 要 fetch-depth: 0 並取回 tag" >&2
  exit 1
fi

base="${tag#v}"
major="${base%%.*}"; rest="${base#*.}"; minor="${rest%%.*}"; patch="${rest#*.}"
count="$(git rev-list --count --first-parent "$tag..$commit")"
computed="$major.$minor.$((patch + count))"

project="src/App/Purrdr.xcodeproj/project.pbxproj"
if git cat-file -e "$commit:$project" 2>/dev/null; then
  versions="$(git show "$commit:$project" | sed -n 's/.*MARKETING_VERSION = \([^;]*\);.*/\1/p' | sort -u)"
  if [ "$(printf '%s\n' "$versions" | grep -c .)" -ne 1 ]; then
    echo "$commit 的 MARKETING_VERSION 不一致或找不到:" $versions >&2
    exit 1
  fi
  printf '%s\n' "$versions" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$' || { echo "$commit 的 MARKETING_VERSION 不是 x.y.z:$versions" >&2; exit 1; }
  if greater "$versions" "$computed"; then computed="$versions"; fi
fi
printf '%s\n' "$computed"
