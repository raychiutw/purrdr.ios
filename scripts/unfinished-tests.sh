#!/bin/sh
# 讀 Swift Testing 的事件檔(--event-stream-output-path,每行一筆 JSON),印出「已開始、還沒結束」的測試(#1468、#1687)。
# 不讀 swift test 的螢幕輸出:那份經過管線會暫存與遺漏,已通過的測試也會看起來沒結束。
# 檔案可能正在寫:最後一行不完整就略過。沒有未結束的就什麼都不印。
# 用法:unfinished-tests.sh <事件檔>
set -eu
jq -rnR '
  reduce (inputs | fromjson?) as $line ({tests: {}, running: {}};
    $line.payload as $p
    | if $line.kind == "test" then .tests[$p.id] = $p
      elif $p.kind == "testStarted" then .running[$p.testID] = true
      elif $p.kind == "testEnded" or $p.kind == "testSkipped" then del(.running[$p.testID])
      else . end)
  | .tests as $tests
  | [.running | keys_unsorted[] | {id: ., test: ($tests[.] // {})}]
  | sort_by(.test.kind == "suite")
  | if length > 0 then "還沒結束的測試:" else empty end,
    (.[] | "  \(if .test.kind == "suite" then "Suite" else "測試" end) \(.test.displayName // .test.name // .id)"
      + (if .test.sourceLocation then "(\(.test.sourceLocation.fileID):\(.test.sourceLocation.line))" else "" end))
' "$1"
