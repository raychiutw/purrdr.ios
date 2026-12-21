#!/bin/sh
# 讀 swift test 的輸出(檔案或 stdin),印出「已開始、還沒結束」的測試(#1468)。
# Swift Testing:  ◇ Test "名稱" started.  /  ✔ ✘ Test "名稱" passed|failed after …  / skipped
#                 Suite 同理(只在列出測試之外另列,方便看卡在哪個 suite)。
# XCTest:         Test Case '-[Module.Class test]' started.  /  passed|failed (… seconds).
# 同名的測試(參數化、不同 suite)以次數相抵:開始幾次、結束幾次,差額就是未結束。
# 沒有未結束的就什麼都不印;永遠回 0(這是診斷工具,不改變 swift test 的判定)。
awk '
function bump(kind, name, d,   key) {
  key = kind SUBSEP name
  if (!(key in count)) { order[++n] = key; count[key] = 0 }
  count[key] += d
}
{
  line = $0
  if (match(line, /^[^ ]+ (Test|Suite) /)) {
    # 去掉開頭的符號與「Test|Suite 」
    sym = line; sub(/ .*/, "", sym)
    rest = substr(line, RLENGTH + 1)
    kind = (substr(line, length(sym) + 2, 5) == "Suite") ? "Suite" : "Test"
    if (rest ~ /^run /) next
    if (rest ~ / started\.$/)               { sub(/ started\.$/, "", rest); bump(kind, rest, 1) }
    else if (rest ~ / (passed|failed) after /) { sub(/ (passed|failed) after .*$/, "", rest); bump(kind, rest, -1) }
    else if (rest ~ / skipped/)             { sub(/ skipped.*$/, "", rest); bump(kind, rest, -1) }
    next
  }
  if (match(line, /^Test Case .-\[[^]]*\]. (started\.|passed|failed)/)) {
    name = line
    sub(/^Test Case .-\[/, "", name); sub(/\]. .*$/, "", name)
    if (line ~ /started\.$/) bump("Test", name, 1); else bump("Test", name, -1)
  }
}
END {
  for (pass = 1; pass <= 2; pass++) {
    kindWanted = (pass == 1) ? "Test" : "Suite"
    for (i = 1; i <= n; i++) {
      split(order[i], p, SUBSEP)
      if (p[1] == kindWanted && count[order[i]] > 0) {
        if (!header) { print "尚未結束的測試(已開始、沒有結束行):"; header = 1 }
        printf "  %s %s", (kindWanted == "Test" ? "測試" : "Suite"), p[2]
        if (count[order[i]] > 1) printf "  (x%d)", count[order[i]]
        printf "\n"
      }
    }
  }
}' "$@"
