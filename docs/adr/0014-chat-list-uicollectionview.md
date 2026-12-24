# ADR-0014:聊天列表改用 UICollectionView，不用 SwiftUI lazy stack

日期:2026-11-23

## 背景

聊天列表原本是 `ScrollView` + `LazyVStack` + `defaultScrollAnchor`／`scrollPosition`。使用者看到的問題:往上閱讀時被工具步驟拉走、展開的工具串自己收起、圖片捲出再捲回先縮成一行、打開聊天閃骨架畫面、畫面停在內容外露出底色(黑框)。

這類問題已修過 37 次(近 400 筆 commit 中，例如 #185、#191、#210、#251、#255、#418、#476)，修補都落在捲動協調層，問題一直回來。根因是 lazy stack 只能畫完一幀後才補捲，列高未知時位置必然錯一幀。

研究見 `docs/research/chat-message-rendering-heeler-herdrchat-herdr.md`:
- herdrchat 的 SwiftUI 版放棄了與 Purrdr 現在相同的組合。
- Heeler 是唯一順暢的參考實作，底層用 UIKit 列表。
- Signal、Telegram、MessageKit 同樣用 UIKit 列表，在同一次排版內補償捲動位置。

## 決策

- 聊天列表改用 `UICollectionView` + 自訂單欄 layout + diffable data source，包進 SwiftUI 使用;列內容仍用 `UIHostingConfiguration` 寫 SwiftUI。
- 自訂 layout 在同一次排版內補償捲動位置(插入新列、往上補舊訊息、列高改變)，底部錨定由 layout 自己計算。
- 直接取代舊列表，不留開關、不並存;舊的 `LazyVStack` 列表與捲動協調 module 同批刪除。
- 捲動只由一個捲動決策者決定，依「跟隨最新」規則(見 GLOSSARY)，每一刻最多一個指令。

## 考慮過但不採用

- **在 SwiftUI 裡翻轉列表**(整個 `ScrollView` 上下顛倒再把列翻回來):底部錨定靠變形而非真實捲動，會壞掉捲動指示器、選取、VoiceOver 閱讀順序與鍵盤互動，列高變化的補償問題仍在。
- **繼續修 `LazyVStack`**:已修 37 次仍復發;問題在框架只能事後補捲，不是哪一處寫錯。

## Consequences

- 新增 UIKit 薄層，可攜核心(ADR-0006)不受影響:時間軸與捲動規則仍是只用 Foundation 的純值。
- 需要在有模擬器的環境驗證排版與捲動，不能只靠單元測試。
- 以後不要把聊天列表改回 SwiftUI lazy stack。

## 補充(2026-11-24):列高快取與程式捲動

實機卡頓記錄(0.51.x、XXXL):大卡頓(≥ 100 ms)全在 `scroll=idle`,其中 9 成同時有 10 次以上的 cell 自適應。固定的 60pt 估計讓每次追加內容、程式跳動都得逐列自適應並補償位移。決定:量過的列高存起來當估計與已知高度(`ChatListHeightCache`),程式捲動很遠就直接跳並在同一輪排版內對準最底,不再動畫跨過整段沒量過的列。守門測試是 `ChatListHeightCacheTests` 與 `tests/PurrdrIOSTests` 的 `ChatSelfSizingTests`。

## 更新(2026-12-01):列表與文字重做

已決定，尚未實作。仍是 `UICollectionView`，不回 SwiftUI lazy stack。

- 連續文字併成一個 `UITextView`，在列表上直接跨段選取，選單含「拷貝為 Markdown」;列內容不再一律用 `UIHostingConfiguration`。捲動中先用 `UILabel`、停下換 `UITextView` 的做法先做原型，有位移或手勢衝突就直接用 `UITextView`。
- 能事先算的高度先算;非同步內容(圖表、圖片)當場換上，靠補償維持位置。驗收是往上閱讀時錨與其上方內容位移 0，被換的那列可往下長高。
- 不能只把 `shouldInvalidateLayout` 在高度改變時一律回 `true`:實測會讓最大字級的問題卡 UI 測試 0/3(master 3/3);限定在沒有跟隨最新時才通過。實測只在 iOS 27 模擬器，iOS 26 與實機未驗。
- 第一版含上色、數學、Mermaid、HTML(ADR-0021)與影片。

## 更新(2026-12-21):hosted view 自己變高後的位移補償只有一個機制

hosted view 之後自己變高(圖片載入、展開區塊)時,`ChatListViewController.remeasureRows` 把量到的真實高度寫進高度記錄,交給 `ChatListLayout.invalidateForMeasuredHeights()`:**位移由 layout 補,控制器不碰 contentOffset**。

- layout 自己持有參考點——跟隨最新是底部、閱讀中是讀者看的列(頂緣看得到的第一列,`ChatListLayoutMath.readingAnchor`)——重排前記下它在畫面上的位置,重排後量它實際移了多少、整段補回。不事先算:向 delegate 重要列高時,畫面外上方「layout 留著舊估計、高度記錄已量準」的列會一起變高(實測 7 列合計 +1088pt),逐列補補不全;而失效 context 的 `contentOffsetAdjustment` 會被夾在舊的可捲範圍內(實測少補 320pt),UIKit 重排時也會自己動位移。
- 已否決:控制器在重量後 `captureAnchor()` → `layoutIfNeeded()` → `restore()`(兩套位移機制,而且沒有避開手指拖動與慣性,會干擾 `DragDriftTracker`)。
- 手指拖動、慣性中只重排、不設 contentOffset(設了會被下一個觸控事件蓋掉,與手勢互相打架):UIKit 重排時自己會調整大部分位移,這段時間讀者看的列可能差一小段(實測 320pt),已知限制,拖動中剛好有 hosted view 變高很少見。**不要**改成拖動中延後重量:cell 會停在舊高度、比 hosted view 矮,被裁掉的區域點不到(`testAgentFiles` 點連結約 2/5 紅,不延後則 5/5 綠)。
- 實測限制:第二個只帶 `contentOffsetAdjustment` 的失效 context 不會被 UIKit 採用;只在 iOS 27 模擬器驗證。

## 更新(2026-12-22):圖片與檔案卡片一出現就占好最終高度;拖動中不放預先位移

調查(分支 `spike/drag-compensation`,`docs/research/chat-list-drag-compensation.md`)結論:手指拖動中,畫面上**已有 cell**、hosted view 之後才自己變高的列,補償不了位移——失效 context 的位移、`contentSizeAdjustment`、第二輪 context、直接設 `contentOffset` 都試過,讀者那列固定少補一個 cell 的高度(實測 320pt)。所以設計決定:

- **卡片先占高度,載入完只換內容**:列顯示後不能才變高。檔案卡片一列的高度只看字級、不看載入狀態(`AgentFileRowLabel`:副標一律保留兩行高度 `lineLimit(2, reservesSpace: true)`,下載進度畫在列底緣的 overlay、不占高度);圖片卡片的縮圖區本來就是固定 180pt;使用者送出、經主機讀回的圖片(`HostSentImageView`)改成**固定框**(單張 220pt 方塊、多張 124pt 方塊格子,與解碼後才知道的尺寸無關,圖在框內等比縮放),不再依解碼後的比例改列高。守門 `AgentCardReservedHeightTests`(各載入、下載狀態 × 預設／XXXL／AX3／AX5 字級,高度等於還沒載入時;以 mutation 驗證)。
- **無法預知的高度維持原做法**:使用者展開、串流中的文字、委派卡完成後多出的統計行,仍走「靜止時重排後量位移補回」;拖動中接受最多一次殘差。
- **拖動中不放預先位移**:原本打算把「畫面外的列變高」的位移在重排前算好放進 `contentOffsetAdjustment`(調查在 spike 的最小原型裡成立)。在 app 實測(真手指、`-demoToolBurst` 長對話,DEBUG 鉤子讓讀者上方畫面外的列各 +100pt)反而更糟:沒放時 `jumps` 0,放了 4 次,殘差 5～10pt、遇到沒量過的列估計值改變時偶有數百 pt 偏差(UIKit 對畫面外的列重排時自己就保持得住讀者那列)。所以拖動中仍只重排。守門 `ChatListAcceptanceUITests.testOffscreenRowsGrowingWhileDraggingDoesNotMoveReader`(真手指,`jumps=` 0)。


## 更新(2026-12-22):聊天泡泡是文字段的背景,不改列結構(#1559、spec #1556)

使用者訊息是 App 綠泡泡;Agent 回覆只有**連續文字段**(段落、標題、清單,含行內程式碼)畫灰泡泡,程式碼區塊、表格、引用、水平線、區塊數學式、工具步驟與各種卡片在泡泡外。

- 泡泡是那段內容**自己的背景**(`chatBubble`),內距是一般版面內距,所以本來就算進列高;文字元件拿到的寬度是扣掉內距後的寬。
- 列的結構、捲動定位、列高快取都不動:**沒有跨列的「一輪」泡泡**,新列加入不重畫前一列。
- 分段只有一處:核心的 `Markdown.segments`(`.text` 在泡泡內、`.block` 在泡泡外);含區塊數學式的段落拆開,文字仍算文字段。
- Agent 泡泡依文字寬度(與使用者泡泡一樣),串流追加時往右、往下長,位移照原本的機制。

考慮過但不採用:一輪一個泡泡(需要跨列計算每列在泡泡裡的位置,新列加進來要重畫前一列)。

## 更新(2026-12-23):閱讀錨守的是螢幕位置;開啟定位完成前不自動補讀(#1097)

往上補讀舊頁期間釘住的閱讀錨原本記「離可見頂端(扣掉上方 inset)多遠」。上方 inset 在釘住期間改變時(搜尋欄收合、橫幅出現、導覽列高度改變),還原位移會讓讀者看的那一列跟著移動(實測 43pt,等於搜尋欄的高度);沒有釘住時 UIKit 本來就不會因 inset 改變移動任何列,兩者不一致。

- `ChatListScrollAnchor` 改記**列頂緣在列表框上的 y**(`screenY`);量測與還原都不再牽涉上方 inset。位移補償與意圖的分工不變:列高改變仍只由 layout 補,意圖仍只由使用者動作改。
- 位置仍夾在可捲範圍內(上方沒有內容時不能停在頂端之外);舊頁併入後範圍變大,釘住的 `screenY` 照樣還原得回去。
- **自動補讀舊頁要等開啟定位收斂**(`ChatPositioning.allowsAutomaticOlderPage`):定位前列表停在頂端,量到的「接近頂端」不是使用者讀到最舊的內容。內容比畫面短時沒有任何捲動會再觸發檢查,所以「開啟定位完成」這個意圖轉換本身(控制器寫入定位狀態的唯一一處)會排一次補查(#473),不論是定位收斂、量到已在最底(定位被擋住時由內容尺寸改變觸發)還是使用者手勢完成的。除錯量測的 `drift=` 與閱讀錨同一語意:基準列在螢幕上的位置。下拉重新整理的轉圈還在時量到的錨記的是含轉圈的螢幕位置;轉圈收起後由可捲範圍夾回頂端,不多出轉圈那一截(只有錨上方在重新整理中長出內容時,那一列會停在轉圈期間看到的位置,上方顯示的是真的內容,不是空白)。

守門:`ChatListScrollAnchorTests`、`ChatPositioningTests`(表格)、`tests/PurrdrIOSTests` 的 `ChatListPinnedInsetTests`(舊頁扣住期間改上下 inset 與視窗尺寸;跟隨最新仍貼底)。
