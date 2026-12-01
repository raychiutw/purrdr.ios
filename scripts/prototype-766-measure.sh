#!/bin/bash
# PROTOTYPE #766(可丟):在 Mac 上一次量完 UILabel／UITextView 互換的版面差、拖曳跳動、捲動 p99 與手勢。
# 用法:scripts/prototype-766-measure.sh [layout|ui|all](預設 all)。結果摘要寫到 .derivedData/proto766-summary.txt。
#   layout:tests/PurrdrIOSTests 的 Prototype766LayoutComparisonTests(同一段文字的高度與像素位移,約 1 分鐘)
#   ui:    PurrdrUITests/Prototype766TextSwapUITests(三種模式各啟動一次 + 三個 XCTest hitch 量測,經 scripts/ui-test.sh 排隊)
set -uo pipefail

what="${1:-all}"
repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"
mkdir -p .derivedData
summary=.derivedData/proto766-summary.txt
: > "$summary"
sim="${PURRDR_SIM_NAME:-iPhone 17}"

if [[ "$what" == layout || "$what" == all ]]; then
  (cd tests/PurrdrIOSTests && xcodebuild test -scheme PurrdrIOSTests-Package \
    -destination "platform=iOS Simulator,name=$sim" -derivedDataPath ../../.derivedData/ios \
    -skipPackagePluginValidation -collect-test-diagnostics never \
    -clonedSourcePackagesDirPath ~/Library/Caches/purrdr-spm \
    -only-testing:PurrdrIOSTests/Prototype766LayoutComparisonTests) > .derivedData/proto766-layout.log 2>&1
  echo "layout 測試結束碼 $?(判定測試紅燈 = tuned 設定仍有位移)" >> "$summary"
  grep -E '\[proto766-layout-summary\]' .derivedData/proto766-layout.log >> "$summary"
  echo "tuned 不一致的組合(最多 30 行):" >> "$summary"
  grep -E '\[proto766-layout\] settings=tuned .* match=0' .derivedData/proto766-layout.log | head -30 >> "$summary"
fi

if [[ "$what" == ui || "$what" == all ]]; then
  rm -rf .derivedData/proto766-ui.xcresult
  scripts/ui-test.sh -testPlan Full -only-testing:PurrdrUITests/Prototype766TextSwapUITests \
    -resultBundlePath .derivedData/proto766-ui.xcresult > .derivedData/proto766-ui.log 2>&1
  echo "UI 測試結束碼 $?" >> "$summary"
  grep -E '\[proto766\]' .derivedData/proto766-ui.log >> "$summary"
  echo "XCTest 捲動 hitch(Hitch Time Ratio 等,單位見原文):" >> "$summary"
  grep -E "testScrollHitches.*(measured|Hitch)" .derivedData/proto766-ui.log >> "$summary"
fi

cat "$summary"
