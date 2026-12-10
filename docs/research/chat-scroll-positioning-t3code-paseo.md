# 聊天訊息列表的捲動定位:T3 Code 與 Paseo 的做法,對照 Purrdr(#1281 與「維持位置」迴歸)

研究日期:2026-12-10。唯讀研究,沒有改程式碼、沒有跑 build 或測試、沒有在 clone 裡執行任何指令。

目的:找出兩個開源專案怎麼算聊天列表的位置(開啟貼底、非同步內容與列高變動、補讀較舊頁、手勢與程式捲動的區分、「跳到最新」鈕),對照 Purrdr 現況,判斷哪些可借用來解 #1281(開啟後沒貼底)與「維持位置」迴歸(載入較舊頁後錨點移動、下拉重新整理)。

| 來源 | commit | 備註 |
| --- | --- | --- |
| t3code(`pingdotgg/t3code`) | `212236267201d2d3398c97991ebd7bb5933b4b1e`(2026-12-10) | `gh repo clone --depth 1`,只讀 |
| paseo(`getpaseo/paseo`) | `494fd3bd341904795474116e59b32b204013dd01`(2026-12-10) | 同上 |
| purrdr.ios | `origin/master` @ `bb6c98b8` | 讀 `ConversationScrollDecider`、`ChatListLayoutMath`、`ChatListView.swift`(含 `ChatListViewController`)、`ChatListIncrement` |
| 設計 A | `chat-bottom-design.md`(本次工作的暫存檔,不在 repo) | 意圖 opening／pinnedToLatest／reading + `target` |

證據格式:`t3/…` 是 t3code 根目錄、`paseo/…` 是 paseo 根目錄、`ios/…` 是 purrdr.ios;`路徑:行號`。**沒有找到的東西會明說**。

**先講結論的限制**:兩個專案的列表元件都是 [LegendList](https://github.com/LegendApp/legend-list)(React 的虛擬化列表,web 與 React Native 同一套;T3 web、T3 mobile、Paseo native 都用它),不是 UIKit。本研究讀的是兩個專案**怎麼用它、在它之上補了什麼狀態機**,沒有讀 LegendList 本身的原始碼與文件(`gh api` 查它的 docs 目錄與程式碼搜尋都回 404,只確認了 repo 最新 commit `8ac8fd1a`)。所以文中凡是「LegendList 內部怎麼做」都只是引用兩個專案的註解所述,**不是我驗證過的**。

---

## 1. 兩專案各自做法

### 1.1 T3 Code

T3 有兩個聊天列表:web/desktop(`t3/apps/web/src/components/chat/`)與 React Native mobile(`t3/apps/mobile/src/features/threads/ThreadFeed.tsx`)。兩者都是 LegendList,但狀態機不同,分開講。

#### 1.1.1 web:意圖是一個小狀態機,量測只是輸入

**意圖的表示**:`TimelineFollow` 只有兩態:`{mode:"following"}` 與 `{mode:"released", atEnd:boolean}`(`t3/apps/web/src/components/chat/timelineViewport.ts:291-293`)。事件只有四種:`navigated`、`followEnd`、`reachedEnd`、`leftEnd`(`:295-299`)。轉移函式 `transitionTimelineFollow` 在 `:307-325`,規則的關鍵是:

- `navigated`(使用者動作):following → released(`atEnd:true`)(`:313`)。
- `reachedEnd`:只有 `released && !atEnd` 才回到 following(`:319`)。註解:「在底部時做了導覽,維持 released,直到列表回報離開再回來,所以在底部按捲動鍵不會重新武裝」(`:317-318`)。
- `leftEnd`:只有 `released && atEnd` 才改成 `atEnd:false`;following 時忽略,註解:「following 時,列表每個串流 chunk 都會離開底部帶一個 frame」(`:321-323`)。

這是**量測(isAtEnd)與意圖(following/released)分開**的標準做法:isAtEnd 只能讓意圖在特定條件下由 released 轉回 following,不能讓 following 轉成 released——只有「導覽」(使用者輸入)能。

**誰能改變意圖**:`TimelineNavigation` 是 viewport 自己的 listener 彙整出來的訊號:`wheel`(含方向)、`touch`、`pointer`(是否在捲軸上)、`key`(含方向)、`scroll`、`command`(UI 動作:minimap、引用、PageUp、scrollToEnd)(`timelineViewport.ts:42-48`)。`navigationReleasesFollow`(`:263-283`)決定每種導覽是否真的放掉 following:向上滾輪／向上鍵只在「內容真的超過視窗」時放掉(`contentScrollsUp`),向下輸入只在「離底超過 band」時放掉(`awayFromEnd`),註解說「在釘住時錯放一次永遠不會重新武裝,串流就停止跟隨」(`:257-262`)。

**手勢 vs 程式捲動**:靠**輸入事件而非位移**判斷。`scroll` 事件本身不算導覽,除非是「向上位移 + (正在拖曳選取文字 或 內嵌 iframe 有輸入) + 確實離底」(`:177-194`);其餘無法解釋的向上位移被明確視為「不是讀者的:內容縮短時瀏覽器會夾住 scrollTop」(`:172-173`)。程式自己的捲動以 `holdProgrammaticScroll()` 計數(`:59`、`:226-234`),持有期間 `createUpwardScrollDetector` 不把向上位移算成使用者(`:179-183`)。

**開啟定位**:`startTimelinePositionRestore`(`t3/apps/web/src/components/chat/useTimelinePositionRestore.ts:54-150`)。流程:每個 thread 的位置存在記憶體 map(`rowId`、`offsetWithinRow`、`scrollOffset`、`atEnd`,上限 100 筆,`timelineScrollAnchoring.ts:94-130`);重新顯示 thread 時 `initialScrollAtEnd` 由 `rememberedPosition?.atEnd !== false` 決定(`MessagesTimeline.tsx:1737-1739`)。開啟時若記憶位置是「讀歷史中」就先 `navigate({releasesFollow:true})` 放掉 following 並 `holdProgrammaticScroll`(`useTimelinePositionRestore.ts:88-89`),用 `scrollToIndex(index, viewOffset: -offsetWithinRow)` 回到存的那一列(`:105-114`);若是貼底,而且 LegendList 的 `initialScrollAtEnd` 已經量過(`listOpenedOn === listIdentityKey`),就**什麼都不做**(註解:「scrollToEnd 會用估計值取代它量到的」,`:115-118`),否則 `scrollToEnd`。之後都跑 **`settleListScroll`**(`:16-43`):每個 frame 對 DOM 重新量 `scrollHeight - clientHeight`,不到目標就 `scrollToOffset` 再來,**連續 2 個 frame 都在目標上才結束**,最多 60 frame(`:8`)。使用者任何導覽訊號都會取消(`:95-100`)。

**非同步高度變動**:兩層。(a) LegendList 的 prop:`maintainScrollAtEnd`(following 時開、`maintainScrollAtEndThreshold={1}`)與 `maintainVisibleContentPosition={{data:true,size:true}}`(`MessagesTimeline.tsx:955-958`、`:1746-1765`);`maintainScrollAtEnd` 在 `!liveFollowEnabled`、還原中、引用定位中、錨定新 turn 時是 `false`(`:1746-1758`),`maintainVisibleContentPosition` 在還原／引用／搜尋時是 `false`(`:1759-1763`)——也就是**同一時間只有一個擁有者可以動 offset**,其餘被關掉。(b) 補償用的自寫 hook:錨定新 turn 的位置在 `onSizeChanged` 時,以 rAF 合併、只在「目前 offset 與當時差 ≤2」時 `scrollToOffset` 還原(`useTimelineFollow.ts:433-463`);composer inset 變大時若 following 就 `scrollToEnd`(`:336-342`);footer 長高時同(`:466-471`)。

**補讀較舊頁**:web 的歷史載入由 `transitionThreadHistoryAutoLoad`(與 mobile 共用的 `t3/packages/client-runtime/src/state/threadHistoryAutoLoad.ts`)驅動,見 1.1.2;web 端 `MessagesTimeline.tsx:1176-1245` 把 `hasMoreHistory/loading/leadingItemId` 接成同步事件。位置本身靠 `maintainVisibleContentPosition: {data:true,size:true}` 讓 LegendList 自己維持。**我沒有讀 LegendList 內部,所以不知道它怎麼維持**。

**「跳到最新」鈕**:`showScrollToBottom` 是 hook 狀態(`useTimelineFollow.ts:194-203`),規則:following 時不顯示(`onIsAtEndChange` 在 `!isAtEnd && following` 時立刻隱藏,`:473-478`);released 且離開底部時才顯示,**顯示有 150 ms debounce、隱藏立即**,註解:「LegendList 在 initialScrollAtEnd 還在穩定時會送 isAtEnd=false 的 scroll 事件」(`:65-68`、`:489`)。pill 以「visit」(一次進入某 thread)為 key,上一個 thread 殘留的 debounce 不會顯示在這個 thread(`:48-52`、`:192-197`、`:225-230`)。`isAtEnd` 本身不直接信 LegendList 的:`resolveTimelineIsAtEnd` 用 `contentLength - scroll - scrollLength <= 40px` 自己算,註解說 LegendList 會重複扣 composer inset(`t3/apps/web/src/components/chat/MessagesTimeline.logic.ts:358-372`)。

#### 1.1.2 mobile:隱藏到落地、關掉 following 時才讓 MVCP 工作

mobile 與 Purrdr 的環境(React Native、iOS、觸控、鍵盤)最接近。

**list 設定**(`t3/apps/mobile/src/features/threads/ThreadFeed.tsx:4975-5040`):`maintainScrollAtEnd`(`{animated:false, on:{dataChange:true,itemLayout:true,layout:true}}`,`threadFeedEndFollow.ts:1-4`)、`maintainScrollAtEndThreshold = 0`(`:6-8`,註解:「只在底部本身重新武裝;短於底部就放開——例如下拉載入更早活動——不能彈回底部」)、`maintainVisibleContentPosition`(常開)、`alignItemsAtEnd`、開啟時 `initialScrollAtEnd: true`,或有「恢復位置」時 `initialScrollIndex:{index, viewOffset}`(`ThreadFeed.tsx:5029-5038`)。

**開啟貼底沒做完前先隱藏**:這是對 #1281 最直接的做法。`settling = feed.length>0 && landedListKey !== feedThreadKey`(`:4073`),list 以 `style={settling ? {opacity:0} : …}` 隱藏(`:4979`);註解:「LegendList 回報 ready、顯示列,但初始捲動期間量到的列仍可能讓它離底數百點;`isAtEnd` 在這段期間一直是 true」(`:4071-4072`)。`reportMetrics` 在 ready 且 `distanceFromEnd <= 2`(或沒在 following、或要跳到某則)時才 `setLandedListKey`(`:4076-4083`);**還有 1000 ms 的保底計時器**,「絕不讓 feed 卡在隱藏」(`:5044-5047`)。`onIsAtEndChange` 傳 `settling || isAtEnd || isFollowingEnd`(`:4087`),註解:「第一次定位前的 offset 0 與列量測期間的空隙,不是使用者離開底部;只有捲離才停止 end following」(`:4085-4086`)。

**手勢 vs 程式捲動**:只認 RN 的原生拖曳事件。`onScrollBeginDrag` 設 `isDraggingRef`、清掉 `reflowAnchor`、取消 reflow 計時(`:5055-5068`);`onScrollEndDrag` 清掉(`:5069-5072`)。使用者離開 following 的判斷在 LegendList 內(`isFollowingEnd`),T3 只讀它(例:`ThreadDetailScreen.tsx:594`、`ThreadFeed.tsx:4087`)。**我沒找到 T3 mobile 自己維護一個 following 意圖狀態機**;意圖由 LegendList 的 `maintainScrollAtEnd` 持有,T3 用 prop 開關與 `isFollowingEnd`/`isAtEnd` 讀值。

**補讀較舊頁**:`threadHistoryAutoLoad.ts`(`t3/packages/client-runtime/src/state/`,595 行,純函式狀態機,與 UI 無關),階段 `idle → requesting → loading → settling`,另有 `paused-error`(`:44-79`)。重點:(a) `viewport.suppressed`(初始定位、thread 切換、搜尋、引用跳轉時為 true,`:24-29`)期間不取樣、不觸發載入;(b) 預取距離依視窗高度與速度(`:117-124`);(c) **前插造成的位移被辨識成「程式位移」**:若內容大小變了而位移差與內容差相差 ≤4 px,視為前插錨定,不算向下使用者捲動(`:125`、`:190-195`,註解「前插列時 offset 因 visible-content anchoring 位移了 deltaContent;忽略這個程式位移,以免被讀成向下使用者捲動」);(d) 載入完進 `settling`(最長 500 ms,`:121`),等版面穩定才回 `idle`;(e) 連續自動載入上限 4 頁(`:120`)。位置維持靠 LegendList 的 `maintainVisibleContentPosition`;list 的 header 放「載入更早」控制(`ThreadFeed.tsx:5084-5090`)。

**非同步列高**:字級或寬度改變使列重排時,T3 mobile **不信 MVCP**:註解「列會重新換行,MVCP 對第一個可見列頂端的保持會讓閱讀線上方的長訊息移動正在讀的段落」,所以在清掉尺寸快取前先取「閱讀線下那一列與線在其中的比例」(`resolveThreadFeedReflowAnchor`,`thread-feed-scroll-position.ts:45-62`),等 `onItemSizeChanged` 報告該列後,下一個 rAF 以 `position + rowTopOffset + ratio*(newSize-oldSize)` `scrollToOffset`(`ThreadFeed.tsx:4580-4616`、`:4780-4830`),並在這段時間 `suppressed` 歷史載入(`:4296-4299`)。

**「跳到最新」鈕**:`showScrollToEndButton = !draftMode && contentPresentation==="ready" && !isAtEnd`(`ThreadDetailScreen.tsx:1580`),`isAtEnd` 狀態來自上面那個 `onIsAtEndChange`(`:630`);沒有 debounce,但 `settling` 期間被當作 true,所以開啟時不閃。離開頁面時記「閱讀位置」(`first.key`、`offset`、`scroll`),下次以 `initialScrollIndex` 恢復(`ThreadDetailScreen.tsx:583-606`)。

### 1.2 Paseo

React Native + web 共用,**列表是 LegendList(native)與一套自寫的 DOM 捲動容器 + TanStack virtualizer(web)**(`paseo/packages/app/src/agent-stream/strategy-resolver.ts:5-14`;web `strategy-web.tsx:1786` `useVirtualizedList: false`、檔內 `ResizeObserver` 在 `:758`、`:1316-1365`)。**對應 Purrdr 的是 native 路徑**,以下以它為主。

#### 1.2.1 意圖與請求:一個明確的 controller

`paseo/packages/app/src/agent-stream/bottom-anchor-controller.ts`(794 行)是與設計 A 最像的東西:

- **模式**:`BottomAnchorMode = "sticky-bottom" | "detached"`(`:4`)。
- **請求**(對應設計 A 的 opening):`BottomAnchorRouteRequest.reason` 是 `initial-entry | resume`(`:6-9`),本機請求 `jump-to-bottom | message-sent | rewind`(`:11-14`);`createRequest` 取消進行中的嘗試、建立 `pendingRequest`、把 mode 設為 `sticky-bottom`、`evaluate(...)`(`:448-468`)。**請求完成條件是「驗證通過」**才清掉 `pendingRequest`(`:306-390`):每次嘗試後排一個 verification frame,`isNearBottom()`(32 px)才算成功,否則重試,最多 `MAX_VERIFICATION_RETRIES = 3`(`:108`、`deriveRetryDisposition`)。
- **阻擋原因**(最關鍵):請求不會在條件未備齊時執行,`deriveBottomAnchorBlockedReason`(`:174-202`)依序回 `waiting_for_history_readiness`(**authoritative history 還沒套用**)、`waiting_for_measurable_viewport`、`waiting_for_measurable_content`(內容高度沒對該 container key 量過)、`waiting_for_post_layout_verification`。也就是**請求持續有效,直到「歷史已就緒 + 量得到 + 驗證貼底」才結案**,不被「第一份(快取)內容」消耗。
- **cache → 完整內容**:`agent-panel.tsx:848` `hasAppliedAuthoritativeHistory = replicaTimelineStatus === "synced"`,`:966-969` `deriveRouteBottomAnchorIntent`(`screens/agent/agent-ready-screen-bottom-anchor.ts:8-23`):進入某 agent 時若歷史已就緒就是 `resume`,否則 `initial-entry`;`isInitialHistoryLoading = initial-entry && !hasCachedHistory && !showHistorySyncError`(`agent-panel.tsx:1340-1343`),`revealInitialHistory = hasCachedHistory || showHistorySyncError`(`:1369`)。歷史狀態變化會呼叫 `notifyAuthoritativeHistoryMaybeChanged()` 讓 pending 請求重新評估(`bottom-anchor-controller.ts:709-713` 的 hook 與 driver 同名方法)。

#### 1.2.2 誰能改變意圖:手勢開始就 detach

- `beginUserScroll()`(`:497-503`):`isUserScrollActive = true`、取消進行中的嘗試、**立刻 `detached`**。註解:「手勢擁有 viewport,所以 following 停止直到手勢結束:底部長出的內容不能移動手指下的列。手勢結束才決定是否恢復」(`:495-496`)。
- `endUserScroll({isAtEnd})`(`:504-536`):`message-sent` 請求仍有效且 sticky 時繼續執行;`isAtEnd` 且 detached → 回 `sticky-bottom` 並排驗證;否則(手指放開不在底)取消請求、`detached`。註解:「手勢在底部以外結束就維持 detached,除非更新的 prompt 送出請求了底部;被動輸出不能移動手指剛放開的列」(`:502-503`)。
- 非手勢的 scroll 事件:`handleScrollNearBottomChange`(`:597-646`)——`shouldDetachFromScrollAway`(`:674-687`)只有在「sticky、不在底、沒有 pending request、沒有 pending verification、且(沒有未驗證的量測變更 **或** 位移 ≥24 px)」時才 detach。也就是**內容/viewport 剛變動而尚未驗證時,小位移不算使用者**。
- 程式捲動的預算:`scrollToBottom` 設 `programmaticScrollEventBudgetRef = 3`(`strategy-native.tsx:298-300`),接下來最多 3 個「離底 ≤8」的 scroll 事件不送給 controller(`:551-590` 一帶的分支)——這是**用計數辨識程式捲動的回聲**。
- **手勢來源**:RN 原生 `onScrollBeginDrag`、`onScrollEndDrag`(延後一個 rAF,讓慣性接手)、`onMomentumScrollBegin/End`(`strategy-native.tsx:591-668`、`:798-801`)。Android 慣性結束只在「仍擁有使用者手勢」時才採信(`:635-643`)。

#### 1.2.3 內容與列高非同步變動:following 時 JS 不動 offset,交給原生 end pin

Paseo native 的做法很特別:`strategy-native.tsx:425-448` 的註解列出「同一時間誰擁有 offset」:

1. list 還沒擺好時:LegendList 的 `initialScrollAtEnd`,列在「量好並就位」前保持隱藏,controller 不動(`isListPlaced`,`:180-181`、`handleListPlaced :695-704`)。
2. following:**原生 end pin**(`native-end-pin.tsx`)。在 content 的第一個原生子節點放一個零高度、絕對定位在底的 View,並用 RN 的 `maintainVisibleContentPosition={{minIndexForVisible:0}}`,讓**原生 UI 執行緒在每次 mount 前後保持底部不動**(`native-end-pin.tsx:10-23`、`:32`)。註解說明為什麼不用 LegendList 的 `maintainScrollAtEnd`:「它在 mount 之後從 JS 捲,成長會先畫在視窗下方一個 frame 以上」(`:13-15`),以及它「依 JS 預測的尺寸捲到預測的底,跑在 native mount 之前,落在真正底部前面,controller 把它讀成使用者捲離」(`strategy-native.tsx:432-435`)。**following 時 JS 只在 viewport 尺寸改變(composer 長高)與明確跳轉時才捲**(`:430-433`)。
3. detached:`maintainVisibleContentPosition={{data:true,size:true,shouldRestorePosition}}`,LegendList 維持第一個可見列,「所以上方載入歷史或下方列長高都不動正在讀的內容」(`:441-443`、`:450-453`);following 時此 prop 為 `false`(`:451`)。
4. disclosure(展開/收合):`holdForDisclosure()` 把 mode 設 detached(`bottom-anchor-controller.ts:545-549`),展開完若仍在底才 `releaseDisclosure` 回 sticky(`:553-565` 一帶)。

**補讀較舊頁**:`history-start-pagination.ts`(149 行純邏輯)。狀態 `dormant | ready | loading | settling | failed`(`:13`),距歷史起點 ≤96 px 才載(`:1`、`:82`),載入完進 `settling` 並 `scheduleSettle`,版面穩定(`settle()`,`:120-135`)才回 `ready`/`dormant`;15 秒逾時 → `failed`(`:58-64`)。list 的 `opacity` 由 `historyStartPaginationState.visible` 控制(`strategy-native.tsx:795`):**第一次填滿完成前整個 list 透明**,`reveal()` 於使用者第一次拖曳或 `revealInitialHistory`(已有快取)時解除(`:592`、`:608-609`)。位置維持在 detached 時全交給 LegendList 的 MVCP(上段第 3 點);web 另有 `reading-anchor.ts`(以閱讀線取錨列、錨列被卸載時找替代列)與前插時「選取範圍用校正後的 offset 算,在以舊 offset 掛載列之前」(`strategy-web.tsx:555-575`)。

**「跳到最新」鈕**:`ScrollToBottomButton`(`view.tsx:317-345`)在 `isNearBottom && !isTimelineDetached` 時回 `null`,即**顯示條件是「不在底」或「controller 是 detached」**。`nearBottom` 是一個外部 store,只有按鈕訂閱(`near-bottom.ts:1-44`),`publishNearBottom`(`strategy-native.tsx:506-520`):detached 時用嚴格 `AT_END_OFFSET_PX`,following 時用較寬的 32 px(註解:「following 時 offset 會落後內容成長一個 frame,較寬門檻避免按鈕閃現」,`:498-505` 一帶);following 開始/停止本身(沒有 scroll)也重新發佈(`:524-526` 一帶)。每個 agent 一個 `nearBottom`,新 agent 一律從「在底」開始(`near-bottom.ts:33-40`)。

---

## 2. 與 Purrdr 現況的差異

(Purrdr 全部讀 `origin/master` @ `bb6c98b8`。)

| 面向 | T3 web | T3 mobile | Paseo native | Purrdr(現況) |
| --- | --- | --- | --- | --- |
| 列表 | LegendList(web) | LegendList(RN) | LegendList(RN)+ 原生 end pin | `UICollectionView` + 自訂 layout |
| 意圖 | `TimelineFollow` 兩態 + 事件(`timelineViewport.ts:291-325`) | LegendList 內的 `isFollowingEnd`,T3 只讀 | `BottomAnchorMode` + `pendingRequest`(`bottom-anchor-controller.ts`) | `isFollowingLatest`(`ConversationScrollDecider.swift:55`)+ 一堆 `hasPending*` 事件旗標 |
| 量測與意圖分開 | 是:isAtEnd 只能 released→following,不能 following→released | 部分 | **是**:`endUserScroll(isAtEnd)` 才決定恢復;scroll 事件需通過 `shouldDetachFromScrollAway` 守衛 | **否**:`applyUserScroll` 用離底距離直接寫 `isFollowingLatest`(`:181-184`) |
| 誰能放掉 following | 使用者輸入事件(wheel/key/touch/pointer/command) | 原生拖曳 | `beginUserScroll`(手勢一開始就 detach) | `scrollViewWillBeginDragging`→`userBeganDragging`,但 `scrollViewDidScroll` 在 `isUserDriven` 時送 `userScrolled`,`isUserDriven = isDragging || isDecelerating`(`ChatListView.swift:197`) |
| 開啟貼底 | `initialScrollAtEnd` + `settleListScroll`(連 2 frame 對 DOM 量到底才結束,最多 60 frame) | `initialScrollAtEnd` + **隱藏到「landed」**(`distanceFromEnd≤2`,1 s 保底) | `initial-entry` **請求持續到「歷史就緒+量得到+驗證貼底」**,最多重試 3 次 | `openedWithContent` 是一次性事件,`needsInitialScroll` 只在第一次有內容時設(`ChatListView.swift:428-431`、`:504`、`:522-525`),快取先顯示就消耗掉 |
| 快取→完整內容 | 同一個 `visit` 內延續 | 同一個 `feedThreadKey` 的 settling | `hasAppliedAuthoritativeHistory` 擋住請求,不被快取消耗 | 無對應;`.refreshed` 不是開啟 |
| 非同步列高 | 兩個 owner 互斥:following 開 `maintainScrollAtEnd`、閱讀開 MVCP;錨定位置 rAF 合併、差 ≤2 才還原 | 同左 + reflow 比例錨(`thread-feed-scroll-position.ts:45-62`) | following 交給**原生 end pin**(JS 不動);detached 交給 MVCP | layout 內補位移(`ChatListLayoutMath.offsetAdjustment`,依 `layout.isFollowingLatest` 複本,`ChatListLayout`)、`layoutMeasured`→settle、`settleOffset` 最多 4 輪,三條平行路徑 |
| 補讀較舊頁 | LegendList MVCP | 純函式狀態機,**前插位移辨識為程式位移**,`settling` 到版面穩定 | 純函式狀態機 + 進行中 list 透明 + `settling` | `.olderLoaded` → `keepVisible(firstVisibleRowID)`(`Decider.swift:155-160`)+ `anchorPin` + `checkOlderPage`(`ChatListView.swift:868-885`) |
| 程式捲動回聲 | `holdProgrammaticScroll` 計數;無法解釋的向上位移不算使用者 | `suppressed` 旗標 | `programmaticScrollEventBudget = 3` | `isUserDriven` 守衛;`layoutMeasured` 與 `userScrolled` 兩種事件 |
| 「跳到最新」鈕 | `!isAtEnd` 且 released;**顯示 150 ms debounce、隱藏立即**;以 visit 為 key | `!isAtEnd`;settling 期間視為在底 | `!isNearBottom || detached`;following 用寬門檻、detached 用嚴格門檻 | `isAwayFromBottom`;following 時延遲 300 ms 才顯示,閱讀中立即(`ConversationView.swift:315-327`) |

---

## 3. 可借用、用來解 #1281 與「維持位置」迴歸的做法

**判準**:能在核心(純邏輯)與 UIKit adapter 兩層分開落地,且不依賴 LegendList/RN 的專屬機制。

### 3.1 借用:請求持續有效,到「驗證貼底」才結案(解 #1281 的核心)

Paseo 的 `pendingRequest` + verification(`bottom-anchor-controller.ts:306-390`、`:448-468`)與 T3 web 的 `settleListScroll`(連續 2 個穩定 frame 才結束,`useTimelinePositionRestore.ts:16-43`)是同一個想法:**「開啟」不是事件,而是一個持續到量測證實的請求**。這正好對上設計 A 的 `.opening`。具體可借:

- `.opening` 結案條件 =「主機內容已套用(`hasAppliedAuthoritativeHistory` 的對應)且連續 N 個排版輪離底 ≤ 容差」,不是「第一次有內容」。快取先顯示不該消耗它(Paseo 用 `waiting_for_history_readiness` 做到)。
- 結案前重試有上限(Paseo 3、T3 web 60 frame),避免像現在 `.layout` 不補額度而永遠不再補。
- 驗證用的容差:Paseo 32 px(following)、T3 mobile 2 px(landed);Purrdr 現有 `settleTolerance = 1`,另有 `nearBottomThreshold = 48`。兩者並用即可。

### 3.2 借用:意圖只被「使用者手勢」放掉;量測只能把 reading 轉回 pinned(解「意圖被誤判丟失」)

T3 web 的 `transitionTimelineFollow`(`timelineViewport.ts:307-325`)與 Paseo 的 `endUserScroll`(`:504-536`)都把「恢復跟隨」放在手勢結束且在底,把「放掉」只給手勢。對照 Purrdr `applyUserScroll`(`Decider.swift:181-184`):距離 ≤48 就設 following,否則放掉。若某次非使用者位移在 `isUserDriven` 為 true 的瞬間(例如轉場手勢的慣性)被送進 `userScrolled`,意圖就永久丟失。可借:

- 「放掉」只在 `userBeganDragging`(手指真的碰了 scroll view)發生,**`userScrolled` 不再獨立放掉**(對應 Paseo `beginUserScroll` 就 detach、`handleScrollNearBottomChange` 另有守衛)。
- `shouldDetachFromScrollAway` 的「內容剛變動而未驗證時,小位移(<24 px)不算使用者」(`:674-687`)可借作 `userScrolled` 之外的非手勢路徑守衛。這**直接對應 #1281 chat-bottom-design 提到的「開啟轉場手勢被當成使用者捲動」那條假說**(尚未證實)。

### 3.3 借用:開啟定位完成前隱藏 list(T3 mobile、Paseo 都做)

T3 mobile:`settling` 期間 `opacity:0`,`landed` 條件 `distanceFromEnd ≤ 2` 或 1 s 保底(`ThreadFeed.tsx:4073`、`:4076-4083`、`:5044-5047`)。Paseo:`isListPlaced`/`historyStartPaginationState.visible` 控制透明(`strategy-native.tsx:795`)。兩者的理由一致:列在量測期間會暴露「還沒到底」的中間狀態,「跳到最新」鈕也會閃。可借:

- 在 `.opening` 持續期間隱藏(或不顯示)「跳到最新」鈕——T3 web 以 debounce 做(150 ms,`useTimelineFollow.ts:65-68`),T3 mobile 把 settling 視為在底(`ThreadFeed.tsx:4087`)。Purrdr 現在 following 時有 300 ms 延遲(`ConversationView.swift:322-325`),但 `.opening` 時意圖不是 following(或是 following 但離底很遠),判斷用的條件要改成讀 `.opening`。
- 是否隱藏整個列表(opacity 0)是設計取捨:**會引入「保底計時器」這個新的複雜度**(T3 mobile 1 s)。建議先只隱藏按鈕,不隱藏列表;若重現測試顯示使用者看得到中間閃動再加。

### 3.4 借用:補讀較舊頁時,把前插造成的位移辨識為「程式位移」並抑制

`threadHistoryAutoLoad.ts:190-195`:內容大小改變且 `|deltaOffset - deltaContent| ≤ 4 px`,視為錨定造成的位移,不計入使用者方向(`PREPEND_ANCHOR_TOLERANCE_PX = 4`,`:125`)。這與 Purrdr 的「維持位置」迴歸直接相關:Purrdr 以 `keepVisible(firstVisibleRowID)` 還原,但在還原與 layout 補償兩條路徑之間,若 `scrollViewDidScroll` 的位移被當成使用者捲動,`isFollowingLatest` 與 `userHasDragged`(影響 `ChatListOlderPageTrigger.wantsOlderPage`)都會被污染。可借:

- 在補讀進行與「版面穩定」之前(T3 `settling` 最長 500 ms;Paseo `settling` 等 `settle()`),**把 `scrollViewDidScroll` 的位移標為 suppressed**,不送 `userScrolled`、不更新閱讀錨。
- `suppressed` 條件擴大到「reflow 中、字級／寬度改變、下拉重新整理」,T3 mobile 的 `viewport.suppressed = historyAutoLoadSuppressed || reflowAnchorRef!==null || reflowScrollPendingRef`(`ThreadFeed.tsx:4296-4299`)。

### 3.5 借用:下拉重新整理後維持原位 = 閱讀中只認「畫面上那一列 + 在列內的比例」

T3 mobile 的 reflow 錨(`thread-feed-scroll-position.ts:45-62`、`ThreadFeed.tsx:4580-4616`)記**閱讀線上的那一列與線在列內的比例**,列重新量測後用 `position + rowTopOffset + ratio*(newSize-oldSize)` 還原,而不是「第一個可見列的頂端」。Purrdr 現況是 `readingAnchor` 選頂緣在可見範圍內的第一列(`ChatListLayoutMath.readingAnchor`,`:45-48`)。可借的是**比例**:當錨列自己重新量高(例如 `.refreshed` 讓該列內容變動)時,頂端對齊會讓閱讀線上的內容移動。這是否就是 Purrdr 下拉重新整理迴歸的原因,**我沒有證據**,只能說 T3 針對同類問題用比例錨。

### 3.6 可考慮但風險較高

- **每次只讓一個擁有者動 offset**(T3 web 在不同狀態關掉 `maintainScrollAtEnd`/MVCP,Paseo 的 `strategy-native.tsx:425-448` 註解逐項列出)。這對應 Purrdr 的三條平行路徑(layout 補償、`layoutMeasured`→settle、`settleOffset`)。設計 A 的 `target` 單一輸出就是同一個想法;兩專案的註解可以當作 Purrdr 設計 A 的「擁有者表」範本。
- **following 時 JS 不捲、交給原生機制**(Paseo end pin)。UIKit 沒有同名機制,見第 4 節。

---

## 4. 不適用之處(web/RN 與 UIKit 的差異)

1. **兩個專案的列表都是 LegendList**,它有 `maintainScrollAtEnd`、`maintainVisibleContentPosition`、`initialScrollAtEnd`、`isAtEnd`、`isFollowingEnd`、`onItemSizeChanged` 等內建行為;Purrdr 是 `UICollectionView` + 自訂 layout,這些要自己用 `contentOffsetAdjustment` 與決策者實作。**兩專案的狀態機大多是在「LegendList 已經維持了一部分行為」的前提下補洞**(例:T3 web 把 `maintainScrollAtEnd` 在不同狀態開關),不能直接當作「完整做法」抄。
2. **Paseo 的原生 end pin**(`native-end-pin.tsx`)依賴 RN 的 `maintainVisibleContentPosition` 與一個自寫的原生 scroll view 子類(`modules/paseo-scroll`,註解在 `:20-23`,**我沒讀那個原生模組**)。UIKit 對等的是 layout 的 `contentOffsetAdjustment` 或 `UICollectionViewLayout.targetContentOffset(forProposedContentOffset:)`,Purrdr 已經用前者,所以這條不是缺的機制,而是 Purrdr 現有的「補償依賴 `layout.isFollowingLatest` 複本」該不該改由單一來源決定(設計 A)。
3. **web 的輸入事件**(wheel、keydown、pointer 在捲軸上、選取文字拖出邊緣、iframe 內輸入、`prefers-reduced-motion`)在 iOS 沒有對應。T3 web 的 `navigationReleasesFollow` 表格大部分是為這些而設;iOS 只需要 `willBeginDragging`、`didEndDragging`、`didEndDecelerating` 與 `isTracking`。借用的是「意圖只由使用者輸入改變」的原則,不是表格內容。
4. **rAF 與 React 狀態更新**:兩專案大量用 `requestAnimationFrame` 與 `useSyncExternalStore` 避免重新 render;Purrdr 的對應限制是 AGENTS.md 的「主執行緒更新規則(#492)」——`updateUIView`／`layoutSubviews` 內不同步改 SwiftUI 狀態,批次延到排版後。兩專案的「等一個 frame 再驗證」可以對應成「排版後一次」,但不要照搬 rAF 計時,否則回到 `scheduleFlush` 的 Task 排程模型(設計 A 想去掉的)。
5. **虛擬化**:LegendList 只掛載視窗附近的列,所以兩專案都要處理「錨列被卸載」(Paseo web 的 `findHiddenAnchorReplacement`,`reading-anchor.ts`)。`UICollectionView` 的 self-sizing 在 Purrdr 以高度快取(`ChatListHeightCache`)處理,問題性質不同(估計高度與實際高度的落差,而非卸載),所以 `reading-anchor.ts` 這一支對 Purrdr 沒有直接價值。
6. **沒有找到的事**:(a) T3 mobile 沒有顯式的「following 意圖」狀態機,意圖在 LegendList 內,所以**無法**從 T3 mobile 借「意圖如何持久」,只能借「隱藏到 landed」與「前插位移辨識」。(b) 兩個專案的測試(例:`paseo/.../bottom-anchor-controller.test.ts` 931 行、`t3/.../timelineViewport.test.ts`)我沒有逐條讀,所以不知道哪些情境他們實測過。(c) 兩專案都沒有「列高估計大幅偏差導致 `contentSize` 之後才更新」這個 UIKit 特有問題的對應解法。

---

## 5. 建議

1. **借用設計**(不借程式):Paseo `bottom-anchor-controller.ts` 是設計 A 的近親——`pendingRequest`(對應 `.opening`/`jumpToLatest`)+ `blockedReason` + verification + `beginUserScroll` 即 detach + `endUserScroll(isAtEnd)` 才恢復。它的**阻擋原因列舉**(歷史就緒、viewport 可量、content 可量、驗證中)很值得在設計 A 的 `target` 查詢裡照抄成「不能下指令的理由」,方便測試。
2. **#1281 的最小修補方向**(與 `chat-bottom-design.md` 第 2 節「先做 B 的 Intent 持久」一致):`.opening` 持續到「主機內容已接上 + 連續 N 輪離底 ≤ 容差」或使用者第一次 `willBeginDragging`;`userScrolled` 不再獨立放掉 following;`.opening` 期間不顯示「跳到最新」鈕。**仍然沒有重現就不該進熱修**(兩專案的註解反覆說明這類問題是時序問題,例如 T3 mobile `ThreadFeed.tsx:4071-4072`)。
3. **「維持位置」迴歸**:先借 3.4 的 `suppressed`(補讀、reflow、下拉重新整理期間不送 `userScrolled`、不更新閱讀錨)。3.5 的比例錨是第二步,需要證據顯示錨列自己重新量高是迴歸原因再做。
4. **不要借**:隱藏整個列表(opacity 0)與 1 s 保底計時器(先只隱藏按鈕);Paseo 的 `programmaticScrollEventBudget = 3` 計數(Purrdr 的 `isUserDriven`/`isDragging` 已足以區分,且計數器在 UIKit 慣性下容易漏算)。

---

## 6. 來源清單

一手來源(皆 `gh repo clone --depth 1`,只讀):

**t3code @ `212236267201d2d3398c97991ebd7bb5933b4b1e`**
- `apps/web/src/components/chat/timelineViewport.ts`(導覽訊號、follow 狀態機、`navigationReleasesFollow`)
- `apps/web/src/components/chat/useTimelineFollow.ts`(visit、pill debounce、`scrollToEnd`、`onIsAtEndChange`、錨定新 turn)
- `apps/web/src/components/chat/useTimelinePositionRestore.ts`(`settleListScroll`、`startTimelinePositionRestore`)
- `apps/web/src/components/chat/timelineScrollAnchoring.ts`(記憶位置、`timelineContentOverflowsViewport`)
- `apps/web/src/components/chat/MessagesTimeline.tsx`(`LegendList` props、`rememberPosition`、歷史自動載入接線)
- `apps/web/src/components/chat/MessagesTimeline.logic.ts:358-372`(`resolveTimelineIsAtEnd`,40 px)
- `apps/mobile/src/features/threads/ThreadFeed.tsx`(`KeyboardAwareLegendList` 設定、settling/landed、reflow 錨、歷史自動載入)
- `apps/mobile/src/features/threads/threadFeedEndFollow.ts`、`thread-feed-scroll-position.ts`
- `apps/mobile/src/features/threads/ThreadDetailScreen.tsx`(`isAtEnd`、跳到最新鈕、離開時記位置)
- `packages/client-runtime/src/state/threadHistoryAutoLoad.ts`(補讀較舊頁狀態機,前插位移辨識)

**paseo @ `494fd3bd341904795474116e59b32b204013dd01`**
- `packages/app/src/agent-stream/bottom-anchor-controller.ts`(模式、請求、阻擋原因、驗證、手勢)
- `packages/app/src/agent-stream/strategy-native.tsx`(LegendList 設定、擁有者表、手勢事件、`publishNearBottom`)
- `packages/app/src/agent-stream/native-end-pin.tsx`(原生 end pin)
- `packages/app/src/agent-stream/history-start-pagination.ts`(補讀較舊頁狀態機)
- `packages/app/src/agent-stream/near-bottom.ts`、`view.tsx:317-345`(跳到最新鈕)
- `packages/app/src/agent-stream/strategy-web.tsx`、`reading-anchor.ts`、`web-virtualization.ts`(web 路徑,只略讀)
- `packages/app/src/panels/agent-panel.tsx`、`packages/app/src/screens/agent/agent-ready-screen-bottom-anchor.ts`(route 請求、歷史就緒)

**purrdr.ios @ `origin/master` bb6c98b8**
- `src/PurrdrCore/ConversationScrollDecider.swift`、`ChatListLayoutMath.swift`、`ChatListIncrement.swift`
- `src/PurrdrFeatures/ChatListView.swift`(含 `ChatListViewController`)、`ConversationView.swift:315-332`

**未讀到的**
- LegendList 本身的原始碼與文件(`gh api` 查 docs 與程式碼搜尋 404)。凡涉及 LegendList 內部行為的敘述,出處是兩個專案的註解,不是我驗證的。
- Paseo 原生模組 `modules/paseo-scroll`(end pin 的原生半邊)。
- 兩專案的測試檔(未逐條讀)。
- `chat-bottom-design.md` 是本次工作暫存檔,不在 repo;其「設計 A」引用的是它第 2 節。
