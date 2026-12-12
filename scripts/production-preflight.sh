#!/bin/sh
# 正式 build 開跑前的檢查(#911、ADR-0026):testflight-production.yml 的第一關,本機也能跑。
#   1. Release 設定是 production、後台網址不是 stage(scripts/app-environment.sh check-release)
#   2. 12 處(含 Beta 設定) MARKETING_VERSION 一致(scripts/marketing-version.sh)
#   3. CHANGELOG.md 有這個版本的段落(GitHub Release 的「本版更新」取自它)
#   (ADR-0035 起不再要求正式版號 >= beta 版本號:兩顆 App 的版本互不相干,Beta App 的 TestFlight 版本不會因正式版而倒退。)
#   4. GitHub Release v<版本> 還不存在(已存在表示這個版本發過了,要先遞增版本號);設 PURRDR_SKIP_RELEASE_LOOKUP=1 略過(本機沒有 gh 或離線)
# 測試可用 PURRDR_CHANGELOG 指向另一份 CHANGELOG。
set -eu
cd "$(dirname "$0")/.."

sh scripts/app-environment.sh check-release
version="$(sh scripts/marketing-version.sh HEAD)"
sh scripts/changelog-section.sh "$version" "${PURRDR_CHANGELOG:-CHANGELOG.md}" >/dev/null

if [ "${PURRDR_SKIP_RELEASE_LOOKUP:-}" != "1" ]; then
  if gh release view "v$version" >/dev/null 2>&1; then
    echo "GitHub Release v$version 已存在,這個版本發過了;先遞增版本號再發正式版" >&2
    exit 1
  fi
fi
echo "OK:正式版 $version 可以開跑"
