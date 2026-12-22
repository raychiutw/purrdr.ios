# 聊天列表:手指拖動與慣性中的位移補償

調查日期 2026-12-22,環境 iOS 27 模擬器(iPhone 17)、Xcode 27。分支 `spike/drag-compensation`(從 PR #1571 的 `fix/flaky-chat-list-tests` 開出)。

## 問題

PR #1571 讓 `ChatListLayout.invalidateForMeasuredHeights()` 持有參考點,重排前記位置、重排後量實際位移再**直接設 `contentOffset`** 補回;手指拖動與慣性中(`isUserDriven`)改成只重排、不補,讀者看的列實測偏 320pt(iOS 專用測試:230.7 → 550.7)。前一位代理的說法「失效 context 的 `contentOffsetAdjustment` 會被夾在舊的可捲範圍、少補 320pt」未經驗證。

## 方法

- **最小 flow layout 原型**(`tests/PurrdrIOSTests/Tests/DragCompensationSpikeTests.swift`):40 列、畫面外上方 15 列由 60 變 200(內容 +2100pt,超過舊的可捲範圍),量讀者列頂緣位移。非拖動,但夾住行為與手勢無關。
- **真的手指與慣性**:在 app 內加 DEBUG 用的實驗鉤子(`chat-list-drag-compensation.spike-harness.patch`,不進主線),拖動或減速中每移動 150pt 就讓讀者上方 6 列各 +100pt 並呼叫 `invalidateForMeasuredHeights()`,共 6 次;以 XCUITest 的 `press(thenDragTo:)`(慢拖)與 `swipeDown(velocity: .fast)`(慣性)驅動。量:`DragDriftTracker` 的 `jumps`/`maxJump`(手指按著時,讀者列移動與手指不等速的次數與最大差),以及每次排版前後讀者列頂緣的最大差 `readerDelta`、減速時間。
- 內容是 `-demoToolBurst` 的長對話(約 300 列,XXXL),大部分列沒量過,所以每次重排除了人為的 +600 還會帶「沒量過的列估計值改變」的大位移(shiftSum 2.8 萬~4.5 萬pt),候選做法要連這些都補得住才算數。

## 結果

### 1. 前一位代理的說法不成立:`contentOffsetAdjustment` 不會被夾住

原型(非拖動),內容 +2100pt:

| 做法 | 讀者列位移 | 最終 offset(預期 3440) |
|---|---|---|
| 不補 | +2100 | 1340 |
| context `contentOffsetAdjustment` | **0** | 3440 |
| `contentOffsetAdjustment` + `contentSizeAdjustment` | 0 | 3440 |
| 先 `contentSizeAdjustment`、第二個 context 補位移 | 0 | 3440 |
| `targetContentOffset(forProposedContentOffset:)` | +2100(完全沒生效) | 1340 |
| 重排後直接設 contentOffset | 0 | 3440 |

`contentOffsetAdjustment` 即使目標超過舊的可捲範圍也補滿,沒有被夾。`targetContentOffset(forProposedContentOffset:)` 的 SDK header 註解是「a layout can return the content offset to be applied during transition or update animations」,只用在轉場與批次更新動畫;`invalidateLayout(with:)` 不屬於這兩種,實測沒生效。前一位代理看到的「少補 320pt」較可能是用**重排前的位置**預先算位移時,漏了沒量過的列的估計值變化(下方 shiftSum),不是夾住。

### 2. 真的手指與慣性(app 內實測)

手指慢拖(6 次、每次 +600pt):

| 做法 | `jumps`(跳動次數) | `maxJump` |
|---|---|---|
| 現況(只重排) | 6 | 100 |
| **context `contentOffsetAdjustment`** | **0** | **0** |
| `contentOffsetAdjustment` + `contentSizeAdjustment` | 1 | 5 |
| 重排後直接設 contentOffset | 0~1(兩次實測 0、1) | 0、100 |
| 直接設 + 調整 pan translation(+/−) | 8 / 2 | 100 / 3 |

慣性中(`swipeDown(velocity: .fast)`,在減速期間 6 次):

| 做法 | 讀者列最大位移 `readerDelta` | 減速時間 | 結論 |
|---|---|---|---|
| 無人為變高(對照) | 0 | 2.43 s | — |
| 現況(只重排) | 50689pt | 2.43 s | 讀者被甩走 |
| **context `contentOffsetAdjustment`** | **16pt** | **2.43 s** | 慣性不被打斷 |
| `contentOffsetAdjustment` + `contentSizeAdjustment` | 16pt | 2.42 s | 同上 |
| 重排後直接設 contentOffset | 61551pt | 2.43 s | **被減速動畫蓋掉**,無效 |
| 直接設 + pan translation | 61551pt | 2.43 s | 無效,手勢已放開、translation 不影響減速 |

結論:拖動中直接設 contentOffset 勉強可行但不穩(與觸控事件競爭,實測 0~1 次跳動);慣性中完全無效;調整 pan translation 沒有幫助。**只有失效 context 的 `contentOffsetAdjustment` 兩者都成立**,UIKit 在同一次排版內套用,不打斷手勢與慣性(減速時間不變)。`contentSizeAdjustment` 沒有好處,反而在拖動中多出 5pt 殘差,不用。

殘差 16pt 的來源沒有查清(推測是同一輪排版內可見 cell 的 preferred attributes 自適應);相對 5 萬 pt 可以忽略,但不是 0。

### 3. 在 app 的 layout 裡,context 位移不是萬能:變高的畫面上 cell 會被少補

把「重排前預先算好」的位移(向 delegate 要每列新高度減 layout 目前高度,合計)放進 `invalidateForMeasuredHeights()` 的 context,在 iOS 專用測試(hosted view 變高的列頂緣在可見頂端上方、仍有 cell,讀者在它下面)重現原本的 320pt:

- 預測值正確:合計 +1412pt,`contentOffsetAdjustment` 立刻套上(didScroll 看到 offset 1975 → 3387)。
- 但排版後 UIKit 又把 offset 拉回 3067(= 少補 320 = 那個變高 cell 自己的高度)。
- 把那個 cell 的 delta 算兩倍(1732)、不算(1092)、加 `contentSizeAdjustment`、加 `invalidateItems`、排版後再送第二個 context 補殘差:**結果全是 3067**,讀者列仍差 320。第二個 context 的位移也被立刻拉回(didScroll 3387 → 3067)。
- 同一個測試改成「不重排,只請 cell `invalidateIntrinsicContentSize()`」:讀者列位移 **0**(UIKit 自適應通道,即 `invalidationContext(forPreferredLayoutAttributes:…)`,#765 已用真手指驗證 `jumps=0`)。

所以「`contentOffsetAdjustment` 被夾在舊的可捲範圍」的說法不精確:沒有被夾,而是 layout 整批重排(delegate metrics)時,UIKit 對**畫面上有 cell 的變高列**另有處理、把位置拉回,與 context 放多少無關(拉回的原因沒有查清)。畫面外沒有 cell 的列(估計值被平均值改掉,實測合計可到數萬 pt)則 context 位移補得住(第 2 節的真手指與慣性實測)。

### 4. 預先量測(候選 3)

在測試 harness 開 36 列 XXXL 長對話:自適應 27 次共 28 ms(單次最長 7.6 ms),約 1 ms/列。全部預先量測的成本與列數成正比(1000 列約 1 秒主執行緒),只能做視窗化;而且擋不住真正的問題來源——hosted view 的非同步變高(圖片、展開)發生在量測之後,拖動中仍會出現估計 → 實測差。不推薦。

### 5. 候選 4(拖動中設位移並調 pan translation)

等同外層事後改位置,違反 ADR-0014「位移只由 layout 負責、不事後改」,而且實測無效(見第 2 節)。不採用。

## 結論與建議

- 拖動與慣性中,**畫面外沒有 cell 的列**(估計值變實測值)可以在同一次排版內用失效 context 的 `contentOffsetAdjustment` 補償,不打斷手勢與慣性(真手指 jumps 0、慣性讀者列只差 16pt、減速時間不變)。直接設 contentOffset、調 pan translation、`targetContentOffset` 都不行。
- **畫面上有 cell、hosted view 在拖動中真的變高的那一列(本題的 320pt)沒有找到可行做法**:context 位移(各種數值)、`contentSizeAdjustment`、`invalidateItems`、第二輪 context、只請 cell `invalidateIntrinsicContentSize()`(行程內測試 cell 不會重新自適應,內容沒長高)、手工組 preferred attributes 走自適應通道(讀者列仍 230.7 → 550.7),結果都是少補 320。每種的實測見上。
- 因此**本分支不改 src**(行為維持 PR #1571),只留研究、harness 與原型測試(`DragCompensationSpikeTests.clampMatrix` 證明最小情境下 context 位移不被夾)。
- **建議的唯一替代設計**:不要讓畫面上的列在顯示後才變高。檔案卡片與圖片載入前先以**預留高度**顯示(圖片:主機 `file.stat`／縮圖尺寸或固定 aspect ratio 的 placeholder;高度在 cell 第一次自適應時就等於載入後的高度),載入完成只換內容、不改高度。這讓 hosted 變高在拖動中根本不發生,也不需要任何位移補償;無法預知尺寸的(展開、串流中的文字)仍走靜止時的「重排後量位移補回」,拖動中接受最多一次殘差。
- 若堅持解決拖動中變高:需要先弄清楚 UIKit 在 flow layout 整批重排時為何把畫面上變高 cell 的位置拉回(本次未查明),建議用 Instruments 的 UICollectionView 排版追蹤或請 Apple Feedback 確認。

## 來源

- UIKit SDK header(`UICollectionViewLayout.h`,iOS 27 SDK):`contentOffsetAdjustment`「delta to be applied to the collection view's current contentOffset」、`contentSizeAdjustment`「delta to be applied to the current content size」、`targetContentOffset(forProposedContentOffset:)` 的註解(見上)。沒有查到說明拖動中行為的官方文件或 WWDC,拖動與慣性行為只有實測。
- 本 repo:ADR-0014 更新 2026-12-21;PR #1571。
- 實測:上列數字皆來自本分支的原型測試與 `chat-list-drag-compensation.spike-harness.patch` 的 app 內實驗(2026-12-22)。
