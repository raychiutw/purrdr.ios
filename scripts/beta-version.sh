#!/bin/sh
# beta build 的版本號(#1207、ADR-0026「beta 版本號」):建置時算出、不 commit 進 master。
#   版本號 = max(tag 算法, 專案版本)(以 x.y.z 數字比較):
#     tag 算法:最近一個正式版 tag(v<x.y.z>,必須是該 commit 的祖先)的 x.y.(z + N),
#       N = 該 tag 之後、該 commit 沿 first-parent 的 commit 數(master 上等於 tag 之後合併的 PR 數)。
#     專案版本:該 commit 的 project.pbxproj 的 MARKETING_VERSION(12 處(含 Beta 設定)必須一致,不一致就失敗)。
#   所以發版 PR 已把專案版本遞增到新版、tag 還停在舊版時,beta 就是新版本號(例:專案 0.59.0、tag v0.58.0 → 0.59.0);
#   兩個正式版之間專案版本不大於 tag 算法結果,維持每次合併遞增。同一個版本號可有多個 build(build 號是 GITHUB_RUN_ID)。
#   該 commit 沒有專案檔(測試用的暫存 repo)時只用 tag 算法。
# ADR-0035 起 beta 是另一顆 App(Beta App),它的版本號與正式 App 互不相干:不再要求「正式版號 >= beta 版本號」(原本的正式版號比對已移除)。
# 算法保留:Beta App 的 TestFlight 每次合併都要遞增,max(tag 算法, 專案版本) 在 Beta App 內單調不減;專案版本跳號只會讓 Beta 版本跳號,無害。
# 用法:
#   scripts/beta-version.sh [commit]           印出 beta 版本號(預設 HEAD);在要算的 repo 裡執行
#   scripts/beta-version.sh greater A B        A 的 x.y.z 嚴格大於 B 時 exit 0,否則 exit 1
#   scripts/beta-version.sh check-release BASE [HEAD]  守門(#1429):HEAD 的 MARKETING_VERSION 相對 BASE 有變時,
#                                              新版號不得小於 BASE 已出過的 beta 版本號(與上面共用同一段計算);沒變就略過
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

beta_version() { # commit:印出該 commit 的 beta 版本號(max(tag 算法, 專案版本))
commit="$1"
git rev-parse --verify --quiet "$commit^{commit}" >/dev/null || { echo "找不到 commit:$commit" >&2; return 1; }

tag="$(git tag --merged "$commit" -l 'v[0-9]*.[0-9]*.[0-9]*' \
  | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' \
  | sort -t. -k1.2,1n -k2,2n -k3,3n | tail -1 || true)"
if [ -z "$tag" ]; then
  echo "$commit 之前沒有正式版 tag(v<x.y.z>):算不出 beta 版本號;checkout 要 fetch-depth: 0 並取回 tag" >&2
  return 1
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
    return 1
  fi
  printf '%s\n' "$versions" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$' || { echo "$commit 的 MARKETING_VERSION 不是 x.y.z:$versions" >&2; return 1; }
  if greater "$versions" "$computed"; then computed="$versions"; fi
fi
printf '%s\n' "$computed"
}

project_version() { # commit:印出專案版本,沒有專案檔印空字串
  git cat-file -e "$1:src/App/Purrdr.xcodeproj/project.pbxproj" 2>/dev/null || return 0
  git show "$1:src/App/Purrdr.xcodeproj/project.pbxproj" | sed -n 's/.*MARKETING_VERSION = \([^;]*\);.*/\1/p' | sort -u
}

if [ "${1:-}" = "greater" ]; then
  greater "${2:?用法:$0 greater A B}" "${3:?用法:$0 greater A B}"
  exit $?
fi

if [ "${1:-}" = "check-release" ]; then
  rbase="${2:?用法:$0 check-release BASE [HEAD]}"; rhead="${3:-HEAD}"
  before="$(project_version "$rbase")"; after="$(project_version "$rhead")"
  if [ "$before" = "$after" ]; then echo "MARKETING_VERSION 沒有變($after),略過"; exit 0; fi
  issued="$(beta_version "$rbase")"
  new="$(beta_version "$rhead" >/dev/null && printf '%s' "$after")"
  [ -n "$new" ] || exit 1
  if greater "$issued" "$new"; then
    echo "新版號 $new 小於 $rbase 已出過的 beta 版本號 $issued:正式版號要接續 Beta 的遞增序列(#1429)" >&2
    exit 1
  fi
  echo "新版號 $new 不小於已出過的 beta $issued"
  exit 0
fi

beta_version "${1:-HEAD}"
