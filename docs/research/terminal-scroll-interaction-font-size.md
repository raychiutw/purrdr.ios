# Pane 終端機的捲動、操作與字級：現況診斷與競品做法(截至 2026-12-04)

> **結論**
> 1. **「慢」可以從程式碼確定原因**:單指滑動是 1:1 跟手、**沒有慣性**,每滑過一個 cell 高度(13pt 字約 15–16pt)才捲一列。要往回看 200 列，手指得滑大約 3,000pt,相當於在 iPhone 上連續滑 4～5 個整螢幕。Heeler 有慣性，T3 Code 沒有，但 T3 Code 的捲動步距下限是 18pt。【現況】【原始碼】
> 2. **「卡」很可能是四個因素疊在一起，要實機量測才能分出比重**。第一，手指移動時畫面要等遠端 frame 回來才動，本機不做任何視覺回饋。第二，每列各送一則 `terminal.scroll`,不合併、不限速、不會過期。第三，herdr 每個 client 只有一個 render 槽位，讀得慢就丟掉中間的 frame,畫面會跳格。第四，herdr 的 ANSI diff 不做位移編碼，捲一列幾乎等於整屏重畫，SwiftTerm 1.19 再用 CoreText 在 main thread 整屏重排。【推論】
> 3. **Heeler 對「捲動卡頓」有一整套做法，最值得參考**。捲動依模式分流;有慣性(放開速度 ≥80 pt/s 才啟動，每毫秒乘 0.998 衰減，低於 20 pt/s 停止);傳輸層把捲動當成可丟棄的意圖：待送列數合併、上限 12 列、每次寫入最多 3 列、間隔 33ms、排隊超過 200ms 就丟、有按鍵進來時直接丟。【原始碼】
> 4. **字級**:Purrdr 預設 13pt、範圍 8–28,**不持久化**(刻意沿用 herdrchat 行為規格 §6.4)。每次進終端機都回到 13pt,使用者嫌字小卻得每次重調，這是最便宜的改善點。競品的方向不一致:Heeler 把預設從 14 **調小**到 8(為了讓 TUI 在 iPhone 放得下)並持久化;T3 Code 手機版預設 10.5、可自訂;Allymote 8–24 放在設定裡。【現況】【原始碼】
> 5. **字放大的代價是欄數變少**:DESIGN.md 已定案「顯示時持有手機尺寸」(#357),字級一變就重算欄列並 resize 主機 Pane,TUI 會重新排版。所以字級要調多大，是可讀性和 TUI 能不能排得下之間的取捨，沒有任何一家能兩全。字級值得做成持久的偏好，讓使用者自己選。【現況】【推論】
> 6. **操作面缺口**:沒有慣性、沒有「跳到底部」(#88 Story 19 的要求只靠「打字就回到底部」間接達成)、沒有點擊送滑鼠(`terminal.mouse`)、沒有選取文字的入口(Pane 終端機的畫面每次重畫，SwiftTerm 內建的選取不實用)。T3 Code 與 Heeler 都提供「Select Text」sheet,把當下畫面的文字凍結後讓使用者選取，成本低。【現況】【原始碼】
> 7. **ADR-0005 不需要推翻**。遠端捲動是 `terminal session control` 的正式 API(herdr #6047 維護者確認)。要改善的是 client 端的手勢、節流與回饋，都不必換傳輸。只有「長距離回看歷史」可以另外評估：用 `pane.read recent` 做唯讀的本機歷史(Allymote 的 `history`、herdr-core 的 `terminal.attach history` 都是這個方向)。這屬於新增功能，不是推翻 ADR-0005。【推論】

## 版本與標記

- Purrdr:`purrdr.ios` master `2bc439e6`(以下 `src/...:行` 都指這個 commit);`purrdr.host` master `277b0ef9`。
- SwiftTerm `1.19.0` = [`464df52`](https://github.com/migueldeicaza/SwiftTerm/tree/464df5207fc2432e16c9a23abe538187196daf5f)(`Package.swift:45` 固定版本)。下文 `ST/` = `https://github.com/migueldeicaza/SwiftTerm/blob/464df5207fc2432e16c9a23abe538187196daf5f/Sources/SwiftTerm/`。
- herdr:`herdrdev/herdr` master [`e8d7d970`](https://github.com/herdrdev/herdr/tree/e8d7d9705a7a2c89cef4dd42079379f05685af87)(2026-11-20)。它和先前研究用的 0.9.5 `ee5bfb50` 只差 4 個 commit,下面引用的行號兩版相同。下文 `HD/` = `https://github.com/herdrdev/herdr/blob/e8d7d9705a7a2c89cef4dd42079379f05685af87/`。
- Heeler:[`1fd117b`](https://github.com/ZingerLittleBee/Heeler/tree/1fd117b8e32b91843555b71837fa0361ff9e51bd)。下文 `HL/` = `https://github.com/ZingerLittleBee/Heeler/blob/1fd117b8e32b91843555b71837fa0361ff9e51bd/`。Clean-room 原則與 `heeler.md` 相同：只描述行為與取捨，不搬程式碼;數字是對方的設定值，不是 Purrdr 的規格。
- T3 Code:[`22f4ae0`](https://github.com/pingdotgg/t3code/tree/22f4ae056acbaba9ef30dd65bf155dd86d5d2c74)。下文 `T3/` = `https://github.com/pingdotgg/t3code/blob/22f4ae056acbaba9ef30dd65bf155dd86d5d2c74/`。
- Allymote:沿用 `allymote-v0.2.48-source-analysis.md`(散布檔美化後的 `web:<行>`)與 `allymote-herdr-communication.md` 的結論，這次沒有重讀。
- 標記沿用 `ios-terminal-component-options.md`:**【文件】** 官方文件;**【原始碼】** 固定 commit 的原始碼;**【議題】** 官方 issue/PR;**【現況】** Purrdr repo;**【推論】** 由前述來源推得、未驗證;**【未查得】** 找不到一手來源。

### 「t3」指的是哪個工具

採用 **pingdotgg/t3code(T3 Code)**。它有真正的終端機:Web 版每個 thread 有一個終端機 drawer(`T3/apps/web/src/components/ThreadTerminalDrawer.tsx`),另有 Expo 寫的手機 app,裡面有原生終端機模組(`T3/apps/mobile/modules/t3-terminal`)。t3.chat 是聊天產品，沒有 pane 或終端機檢視，所以不納入。【原始碼】

---

## 1. Purrdr 現況：一次滑動經過哪些環節

### 1.1 路徑

| # | 環節 | 位置 | 說明 |
|---|---|---|---|
| 1 | 手勢 | `src/PurrdrFeatures/PaneTerminalView.swift:634-674` | Pane 終端機把 SwiftTerm 的 `isScrollEnabled` 關掉(`:545`),另加單指 `UIPanGestureRecognizer`。`gestureRecognizerShouldBegin` 只接垂直分量較大的滑動(`:648-652`)。`.changed` 時以 `translation.y / cellHeight` 取整數列數，和上次的差值就是這次要捲的列數(`:664-670`)。`.ended` 沒有處理(`default: break`),**沒有慣性** |
| 2 | model | `src/PurrdrAgentFeatures/PaneTerminalModel.swift:322-328` | `scroll(rows:)` 對每一列各 `yield` 一則 `.scroll(lines: 1)`,註解寫明是為了讓 vim／less 一則只算一格 |
| 3 | 寫入佇列 | `PaneTerminalModel.swift:209-216` | 每條連線只有一個寫入 Task,依序 `await connection.send`。它等的是「寫出去」,不等 frame 回來。佇列沒有上限、不合併，也不會過期 |
| 4a | SSH | `src/PurrdrCore/PaneTerminal.swift:125-138`、`:248-249` | 每則一行 NDJSON 寫進 `herdr terminal session control` 的 stdin |
| 4b | HTTPS | `src/PurrdrHTTPS/HTTPSHostConnection.swift:470-492`、`HostServiceSession.swift:157-160` | 每則包成 `pane.terminal.scroll` 放進 WebSocket 送出佇列。主機服務收到後原樣轉成一行 stdin(`purrdr.host` `host-service/service/src/pane_terminal.rs:96-104`),stdout 的 frame 也逐行轉回去(`:119-180`),**中間沒有合併**。比 SSH 多一跳 |
| 5 | herdr | `HD/src/server/pane_input.rs#L128-L185` | 依 pane 狀態分流(見 §2.1)。一般 shell 時捲主機端 scrollback |
| 6 | herdr render | `HD/src/server/headless.rs#L546-L605`、`HD/src/app/mod.rs#L39` | 每輪主迴圈最多先處理 64 個 client 事件，再決定要不要 render,最短間隔 16ms。**同一週期內的多則 scroll 會合併成一個 frame** |
| 7 | 回傳 frame | `HD/src/protocol/render_ansi.rs#L84-L130` | 逐 cell 比對上一個 frame,只寫有變的 run,沒有 scroll region／`CSI S` 位移編碼。捲一列時，內容密集的畫面幾乎每列都變 |
| 8 | client 解析與畫 | `PaneTerminal.swift:76-122` → `PaneTerminalModel.swift:234-283` → `PaneTerminalView.swift:582`(`view.feed`) | 都在 main actor。SwiftTerm `feedFinish` 以約 16.67ms 節流後 `setNeedsDisplay`,dirty 範圍碰到最後一列就擴大成整個畫面(`ST/Apple/AppleTerminalView.swift#L2290-L2410`、`#L2744-L2751`);`draw(_:)` 每列重建 `NSAttributedString` 與 `CTLine`,1.19 沒有逐列快取(`#L1755-L1775`、`#L1864`) |
| 9 | 輸入元件跟游標 | `PaneTerminalView.swift:711-714` | 每次 `rangeChanged` 都會觸發 `terminalDisplayDidUpdate()`,重新定位輸入元件 |

### 1.2 從程式碼找到的「慢」與「卡」的成因

| 成因 | 判定 | 依據 |
|---|---|---|
| **沒有慣性**,放開手指就停 | 讀碼可確定 | `pan(_:)` 只處理 `.began`／`.changed`(`PaneTerminalView.swift:660-673`) |
| **捲動比例固定 1 cell = 1 列，沒有加速** | 讀碼可確定 | `:664`。13pt 字的 cell 高度約 15–16pt【推論：依等寬系統字的行高估算】,回看 200 列約要 3,000pt 的手指位移 |
| **整數截斷**:`Int(translation / cellHeight)` 向零取整，手指滑不滿一個 cell 不會動 | 讀碼可確定 | `:664`。慢慢滑的時候會覺得「黏」;換方向時要多滑一格才開始動【推論】 |
| **本機沒有即時回饋**:手指移動時畫面不動，要等 frame 回來 | 讀碼可確定(機制);延遲大小要量測 | Pane 終端機的本機 scrollback 是空的(`PaneTerminalModel.swift:99` 的註解),SwiftTerm 沒有東西可以先捲 |
| **每列一則訊息，不合併、不限速、不過期** | 讀碼可確定(機制);影響要量測 | `:322-328`、`:209-216`。快速甩動時佇列裡可能已累積幾十則，放開手指後畫面還會繼續捲一下(「拖尾」)【推論】。herdr 端會合併成一個 frame(§1.1 第 6 列),所以主要成本是 N 則 JSON、N 次寫入與 N 次 ghostty 呼叫，不是 N 個 frame |
| **herdr 只有一個 render 槽位，讀得慢就丟掉中間的 frame** | 原始碼可確定;client 端會不會觸發要量測 | `HD/src/server/headless/render.rs#L989`(槽位滿時標 `defer_full_render`)。client 的 SSH 通道或 main thread 跟不上時，畫面會從 A 直接跳到 D,看起來就是「跳格」【推論】 |
| **捲一列約等於整屏重畫，SwiftTerm 1.19 在 main thread 用 CoreText 整屏重排** | 原始碼可確定;耗時要用 Instruments 量 | §1.1 第 7、8 列。SwiftTerm 預設不用 Metal(`ST/iOS/iOSTerminalView.swift#L392-L423`,要呼叫 `setUseMetal(true)` 才會開) |
| **HTTPS 多一跳** | 讀碼可確定(多一跳);延遲要量測 | WebSocket → 主機服務 → herdr stdin,frame 反方向再走一次 |
| SwiftTerm 的 `panMouseGesture` 和我們的 pan 搶觸控 | **對 Pane 終端機不成立** | SwiftTerm 只在模擬器看到滑鼠模式時才加這個手勢(`ST/iOS/iOSTerminalView.swift#L3159-L3166`)。herdr 的 frame 不轉送 `?1000h` 這類模式(`terminal-width-research.md` §1 表格),所以 Pane 終端機不會進入這個模式。登入 Shell 會，但它走本機 scrollback,也不加我們的 pan |
| SwiftTerm 的選取拖曳手勢(`panSelectionGesture`)和我們的 pan 搶觸控 | 要實機確認 | 雙擊、三擊或長按選單的「Select」會進入選取，這時 SwiftTerm 才動態加上 pan(`ST/iOS/iOSTerminalView.swift#L1119-L1135`),整個檔案沒有設 gesture delegate 協調。不過 Pane 終端機的畫面隨時會被 frame 重畫，選取本來就不穩 |

### 1.3 其他現況

- **字級**:`TerminalFontSize.range = 8...28`、`default = 13`(`src/PurrdrAgentFeatures/TerminalSessionModel.swift:96-100`)。只存在記憶體(`PaneTerminalModel.swift:28-29`,理由是行為規格 §6.4 的「刻意不持久化」)。調整方式有「Aa」選單(較大、較小、預設，`PaneTerminalView.swift:240-253`)與捏合(`:676-682`)。捏合每次 `.changed` 都把字級取整數後設定 `view.font`,SwiftTerm 隨即重算 cell 與欄列(`ST/Apple/AppleTerminalView.swift#L297-L318`),接著 `viewDidResize` 以 250ms 去抖送出 `terminal.resize`(`PaneTerminalModel.swift:115-131`),主機 Pane 重新排版並回傳 full frame。字型是 `UIFont.monospacedSystemFont`(`:616-618`),系統「粗體文字」會換成 semibold;**不跟隨 Dynamic Type**。【現況】
- **按鍵列**:esc、tab、ctrl、alt(黏著)、←↓↑→、`/`、`-`、`|`、`~`、home、end,可以橫捲;列尾固定「貼上」和「鍵盤開關」(`PaneTerminalView.swift:261-352`)。沒有 Enter、⇧Tab、Backspace、PgUp/PgDn、^C 的單鍵。【現況】
- **Page Up／Down**:只有實體鍵盤可用，送 `source: page_key`(`PaneTerminalModel.swift:330-334`)。【現況】
- **跳到底部**:沒有。#88 Story 19 要求「捲動回看後有方法回到最新輸出」,目前只靠 herdr「任何輸入都會 `scroll_reset()`」(`HD/src/server/pane_input.rs#L191`)間接回到底部。frame 也不帶捲動位置(`terminal-session-control-macos.md` §捲動)。【現況】【原始碼】
- **點擊**:只把焦點交給輸入元件，不送 `terminal.mouse`(`allymote-v0.2.48-web-feature-matrix.md:219`)。【現況】
- **選取複製**:沒有 Purrdr 自己的入口，只有 SwiftTerm 內建的雙擊、三擊和長按選單(`ST/iOS/iOSTerminalView.swift#L1137-L1156`)。【現況】
- **鍵盤遮擋**:Pane 終端機在鍵盤升降時不改欄列，只捲到游標(`pinsAgainstKeyboard`,`PaneTerminalView.swift:547-548`、`TerminalKeyboardViewport`)。【現況】

---

## 2. 各工具怎麼做終端機捲動

### 2.1 herdr(主機端，決定 Purrdr 送出的捲動怎麼生效)

- `terminal.scroll` 依 pane 狀態分流(`HD/src/server/pane_input.rs#L128-L185`):【原始碼】
  - `page_key`:pane 允許時捲主機 scrollback `lines` 列，否則送 `ESC[5~`／`ESC[6~`。
  - 程式開了滑鼠回報：先 `scroll_reset()`,再編碼成**一個**滾輪事件，`lines` 不用。
  - alternate screen 加上 mode 1007、沒有滑鼠回報：先 `scroll_reset()`,再送**一個**方向鍵。
  - 一般 shell:`scroll_up/down(lines.max(1))`,也就是 libghostty 的 `scroll_viewport_delta`(`HD/src/pane/terminal.rs#L1773-L1785`)。
- `lines` 是 `u16`,CLI 只擋 0(`HD/src/client/terminal_sessions.rs#L284-L286`)。stdin 每一行馬上轉成一則 socket 訊息，**CLI 與 server 都不合併輸入**(`HD/src/server/headless.rs#L1338-L1365`);合併只發生在 render 這一層(§1.1 第 6 列)。【原始碼】
- 桌面 TUI:滑鼠滾輪每格捲 `ui.mouse_scroll_lines` 列，預設 3(`HD/src/config/model.rs#L961-L962`),**沒有加速**【未查得：程式碼裡找不到加速邏輯】;scrollback 上限 `advanced.scrollback_limit_bytes`,預設 10,000,000 bytes;`ui.pane_scrollbars` 預設開啟，捲軸可以拖曳;copy mode 是 `prefix+[`。沒有專用的「跳到底部」鍵，任何輸入都會回到底部。【原始碼】
- socket API 有 `pane.scroll {pane_id, offset_from_bottom}`(絕對位置,0 就是捲到底)和 `pane.scroll_changed` 事件(帶 `{offset_from_bottom, max_offset_from_bottom, viewport_rows}`);事件是以快照比對差異產生的(`HD/src/api/subscriptions.rs#L238-L246`)。**也就是說，做「跳到底部」按鈕需要的資料和動作都有**,只是不在 control 串流上，要另外接 API。【原始碼】
- 主機 scrollback 是整個 Pane 共用的：手機捲動時，電腦上同一個 Pane 也會跟著捲。【推論】
- herdr #5633(SSH 遠端、pane 持續重繪時捲動延遲)以 duplicate 關閉;#6047(在 session control 開放輸入模式的提案)以 not planned 關閉，維護者表示 `terminal.scroll`／`terminal.mouse` 依 pane 模式編碼就是正式做法。0.9.5 之後沒有新的 release。【議題】

### 2.2 herdr 官方行動端

- 官方 Herdr mobile(iPhone、iPad、Android)透過 SSH 連 **herdr-core**,頁面寫明「Herdr TUI isn't supported」;按鍵列有 Esc、Ctrl、Tab、方向鍵，可以自訂;另有 compose 輸入、貼圖與聽寫(https://herdr.dev/mobile)。【文件】
- 終端機怎麼呈現、捲動在本機還是遠端、字級：【未查得】。三個官方 repo 都沒有 mobile 的原始碼。
- herdr-core 的 `terminal.attach` 有 `history` 參數(attach 時先送出多少行 scrollback,[`hc.openrpc.json#L2494-L2505`](https://github.com/herdrdev/herdr-core/blob/53ff0d0af9cc5c3ddc8b9e91cd7342700b2896d2/schema/hc.openrpc.json#L2494-L2505))。【原始碼】行動端很可能在本機保留歷史、自己捲動。【推論】
- 另外,herdr 文件建議在手機上用一般 SSH app(例如 moshi)跑 TUI(`HD/docs/next/website/src/content/docs/how-to-work.mdx#L47-L58`)。【文件】

### 2.3 Heeler(iOS,libghostty)

- **分流和 herdr 一致**:遠端開了 mouse tracking 就送 wheel report(落在手指所在的 cell);alternate screen 沒開 mouse tracking 就送方向鍵;兩者都不是才捲 libghostty 的本機 scrollback(`HL/Sources/Heeler/Terminal/TerminalTouchScroll.swift#L265`、`HL/Sources/Heeler/Terminal/TerminalScreenView.swift#L2252`)。Heeler 直接接 PTY,看得到程式的模式，可以自己判斷;Purrdr 經 control 看不到模式，所以交給 herdr 判斷。【原始碼】
- 它走 `herdr terminal attach` 時，client 一直停在 alternate screen,本機 scrollback 是 0,歷史只能從遠端看(`HL/Sources/Heeler/Terminal/TerminalScrollControl.swift#L51`)。**這和 Purrdr 的處境相同**。【原始碼】
- **慣性**:放開時速度至少 80 pt/s 才啟動，上限 ±4000;以 CADisplayLink 驅動，每毫秒把速度乘上 0.998,低於 20 pt/s 停止;慣性進行中點一下只會停止，不會送出點擊。累加器以 cell 高度(最小 8pt)換算列數，換方向時歸零(`HL/Sources/Heeler/Terminal/TerminalScreenView.swift#L2710-L2750`)。滑鼠與觸控板的滾輪沒有慣性(Heeler #512、PR #528)。【原始碼】【議題】
- **傳輸層節流**(Heeler PR #595「keep the terminal and connection through a stall」):捲動被當成「可以丟掉的意圖」,和按鍵分開處理。待送列數合併、上限 12 列;每次寫入最多 3 列、間隔 33ms;排隊超過 200ms 就丟;有按鍵進來時丟掉待送的捲動;上一次 SSH 寫入完成後才取下一筆(`HL/Sources/Heeler/Transport/TerminalAttach.swift#L584-L596`)。【原始碼】【議題】
- **沒有傳統的「跳到底部」**,改成「上一則／下一則使用者訊息」跳轉：送 wheel 給遠端、讀回重畫的畫面並比對內容，判斷有沒有到;往下跳到沒有更新的訊息時回到即時輸出。只有遠端開了 mouse tracking 時才顯示(Heeler #268、`HL/Sources/Heeler/Console/MessageJumpControl.swift`)。捲動位置指示：【未查得】。【原始碼】【議題】
- ADR 0004 記載，它離開 SwiftTerm 的原因之一，是 SwiftTerm 在 alternate screen 的 TUI 上要由 app 自己翻譯手勢(`HL/docs/adr/0004-libghostty-terminal.md`)。【文件】

### 2.4 T3 Code

- 終端機**不是 xterm.js**。Web、iOS、Android 都用官方 libghostty-vt:Web 編成 wasm 後自己用 Canvas 畫;iOS 用 xcframework(t3code PR #47914);Android 走 JNI(`T3/apps/web/src/terminal/ghostty/README.md`)。【原始碼】【議題】
- PTY 在 server 端(node-pty),server 保留 5,000 行、8MB 歷史，重新連線時回放;client 的 scrollback 上限 10MB(`T3/apps/server/src/terminal/Manager.ts#L108`、`T3/apps/mobile/modules/t3-terminal/ios/VTTerminalViewport.swift#L70`)。所以捲動是**本機 scrollback**。【原始碼】
- iOS 單指拖曳的步距是 `max(字級 × 1.15, 18pt)`(`T3/apps/mobile/modules/t3-terminal/ios/T3TerminalView.swift#L173-L174`、`#L454`)。分流:mouse tracking 時送 wheel report,列數多少就重複幾次;alternate screen 加 DEC 1007 時送方向鍵;其他情況捲本機 viewport。【原始碼】
- iOS 和 Web 都找不到 velocity／momentum,判定為**沒有慣性**【推論】;輸入或貼上時一律捲回底部(`T3TerminalView.swift#L745`);跳到底部按鈕：【未查得】。手機網頁版曾經完全不能捲動(t3code #2141,已關閉)。【原始碼】【議題】

### 2.5 Allymote

- Web/PWA 用 xterm.js,另有自製渲染的換行模式。Agent pane 往上捲會接到對話紀錄;shell pane 往上捲時以 `history`(`pane.read recent`)載入歷史，從 2,000 行起加倍到 20,000 行;方框內上下滑送滾輪(`allymote-v0.2.48-source-analysis.md:381`、`:156`)。**歷史是放在本機捲的**。【原始碼(散布檔)】
- 畫面本身是每 150ms 輪詢 `pane.read visible` 的整屏快照，不用 `terminal session control`(`allymote-herdr-communication.md` 第 15 點)。【原始碼(散布檔)】
- 慣性、加速、跳到底部：既有研究沒有記錄【未查得】。xterm.js 的觸控捲動是瀏覽器原生捲動，在 iOS 上通常有慣性，但沒有回到 Allymote 的散布檔確認。【推論】

### 2.6 比較表(捲動)

| | Purrdr | herdr 桌面 TUI | Heeler | T3 Code(手機) | Allymote |
|---|---|---|---|---|---|
| 歷史在哪 | 遠端(herdr scrollback) | 本機(就是主機) | 遠端(attach 在 alt screen) | 本機(server 回放) | 本機(`history` 載入) |
| 慣性 | 無 | 不適用(滾輪) | 有(80 pt/s 啟動、0.998/ms) | 無【推論】 | 【未查得】 |
| 步距 | 1 cell | 每格 3 列 | 1 cell(最小 8pt) | max(字級×1.15, 18pt) | 【未查得】 |
| 送出節流 | 無(每列一則) | — | 合併、上限 12、每次 3 列/33ms、200ms 過期、按鍵優先 | 不需要(本機捲) | — |
| 跳到底部 | 無(打字就回到底部) | 無(輸入就回到底部) | 訊息跳轉(取代) | 輸入就回到底部 | 【未查得】 |
| 位置指示 | 無 | 捲軸(可拖曳) | 【未查得】 | 【未查得】 | 【未查得】 |

---

## 3. 操作：按鍵列、修飾鍵、選取複製、手勢、輸入、鍵盤

| | Purrdr | Heeler | T3 Code(手機) | herdr 官方 mobile | Allymote |
|---|---|---|---|---|---|
| 按鍵列 | esc tab ctrl alt ←↓↑→ / - \| ~ home end;固定貼上與鍵盤開關 | Direct Input 時：Esc、Tab、⇧Tab、方向鍵、Backspace、⇧Enter(可橫捲);Paste、Enter、More 固定;順序寫死(`HL/Sources/Heeler/Console/InputShortcutStripPresentation.swift#L39`) | ctrl、alt(主機是 Mac 時換成 cmd、ctrl)、方向鍵、esc、tab、clear、~、\|、/、-;固定 Paste 與收鍵盤(`T3/apps/mobile/src/features/terminal/ThreadTerminalRouteScreen.tsx#L587`) | Esc、Ctrl、Tab、方向鍵，可自訂【文件】 | Esc、Tab、⇧Tab、方向鍵、Enter、^C、y、n、⌫(`allymote-v0.2.48-web-feature-matrix.md:198`) |
| 修飾鍵 | ctrl／alt 黏著一次 | 全尺寸鍵盤有 Ctrl／Alt／Shift 一次性修飾，另有 F1–F12、PgUp/PgDn、Home/End、Insert(`HL/Sources/Heeler/Terminal/TerminalKeyboard.swift#L8`) | ctrl／alt(或 cmd) | Ctrl | Ctrl 單次 |
| 主要輸入 | 系統鍵盤直接打進終端機(自己的輸入元件，支援組字浮層) | 預設是原生 Composer,Direct Input 預設關(ADR 0013、0016) | 隱藏的 UITextField | compose 輸入 | — |
| 點擊 | 只取得焦點 | alt screen 或 mouse tracking 時送給遠端;鍵盤只在游標附近(44pt 帶狀;alt screen 時 132pt)或畫面底部 1/4 才叫出(Heeler #90、PR #92) | 【未查得】 | 【未查得】 | 送 SGR 滑鼠點擊(點選 TUI 選項) |
| 選取複製 | SwiftTerm 內建(雙擊、三擊、長按選單) | libghostty 的行內選取，選單有 Copy／Paste(PR #650) | 長按選單有「Select Text」:凍結當下畫面的文字，開成 sheet 讓使用者選(`T3TerminalView.swift#L514`) | 【未查得】 | 【未查得】 |
| 鍵盤遮擋 | 不改欄列，捲到游標 | 切換 Tools 鍵盤時沿用系統鍵盤高度，不重排格線(ADR 0013) | Android 開鍵盤時會往上跳(t3code #14464) | 【未查得】 | — |

觀察【推論】:

- Purrdr 按鍵列少了 Agent TUI 最常用的幾個鍵:**Enter、⇧Tab(Claude Code 切換模式)、^C、Backspace**。Allymote 和 Heeler 都有，PgUp/PgDn 在沒有實體鍵盤時也按不到。
- Pane 終端機的畫面隨時會被 frame 重畫，行內選取很容易被打斷。T3 Code 的「Select Text」sheet(凍結當下畫面)比較適合 Purrdr。`PurrdrTerminalView` 已經會為 VoiceOver 組出畫面文字(`ios-terminal-component-options.md` §1),可以直接拿來用。
- 點擊送 `terminal.mouse` 可以直接點選 TUI 的選單;herdr 會依 Pane 是否開了滑鼠回報決定要不要轉送(`terminal-session-control-macos.md`:沒開時會被丟掉),所以 app 端不必判斷模式。

---

## 4. 字級

### 4.1 各工具的設定

| | 預設 | 範圍 | 調整方式 | 持久化 | Dynamic Type |
|---|---|---|---|---|---|
| Purrdr | 13pt | 8–28(整數) | Aa 選單、捏合 | **否**(刻意) | 否(只跟「粗體文字」) |
| herdrchat(行為規格 §6.4) | 13pt | 8–28 | 捏合 | 否(刻意) | — |
| Heeler | **8pt**(#256 由 14 改成 8,讓 TUI 在 iPhone 放得下) | 4–32(整數) | 捏合(停用 Ghostty 內建的，改成自己寫入設定)、⌘+/⌘- | 是(全 app 共用) | 【未查得】 |
| T3 Code 手機 | 10.5pt | 6–14(每格 0.5) | 預設依 app 基礎字級等比推算;開「Custom font size」後用 slider | 是 | 跟 app 基礎字級，不確定是否等於系統 Dynamic Type【未查得】 |
| T3 Code Web | 12 | 6–32 | 設定 `fontSizeTerminal` | 是 | — |
| Allymote | 【未查得】 | 8–24 | 設定的 Text size | 是(設定項) | — |

出處：Heeler `HL/Sources/Heeler/Settings/TerminalZoomSettings.swift#L10-L26`、`HL/Sources/Heeler/Terminal/TerminalScreenView.swift#L2296`、`#L2617`,字型選項在 `HL/Sources/Heeler/Settings/TerminalFontSettings.swift`(JetBrains Mono 預設、IBM Plex Mono、Menlo、Courier New);T3 Code `T3/apps/mobile/src/features/terminal/terminalPreferences.ts#L1-L11`、`T3/apps/mobile/src/lib/appearancePreferences.ts#L85`、`T3/packages/contracts/src/settings.ts#L202`;Allymote `allymote-v0.2.48-source-analysis.md:381`、`:387`。【原始碼】

### 4.2 欄數的取捨

- DESIGN.md「Pane 終端機的尺寸」(#357,2026-11-22 定案採 Heeler 做法):顯示時以手機的欄列接上並持有尺寸，**旋轉與捏合字級會重算欄列並 resize**。所以字放大 → 欄數變少 → 主機 Pane 也跟著變窄、TUI 重新排版。不會出現手機和主機欄數不一致的問題，但字越大,TUI 越擠。【現況】
- 估算【推論，未量測】:等寬系統字的字寬大約是字級的 0.6 倍。393pt 寬的 iPhone 直向、扣掉邊距後:13pt 約 50 欄、16pt 約 40 欄、18pt 約 36 欄、10pt 約 65 欄。Claude Code 這類 TUI 在 40 欄以下，框線與狀態列會明顯擠壓。實際欄數以 SwiftTerm 回報的 `sizeChanged` 為準。
- Heeler 選擇預設 8pt(偏向放得下),Purrdr 的使用者覺得 13pt 太小(偏向看得清楚)。**沒有一個預設值能同時滿足**,所以持久化的使用者偏好比換一個預設值更重要。【推論】
- 閱讀交給聊天畫面的分工不變(`terminal-width-competitors.md` §5 第 3 點);終端機主要拿來處理例外狀況(選單、權限提示、Esc／^C)。

### 4.3 SwiftTerm 的字型與縮放 API(1.19.0)

- `font` setter 會建立 `FontSet`、自動推導粗體與斜體 → `resetFont()` → 取消選取(`ST/iOS/iOSTerminalView.swift#L301-L309`)。`resetFont()` 會清快取、用 ascent+descent+leading 乘上 `lineSpacing` 算出 cell 尺寸 → `resize(cols:rows:)` → 整個 view 重畫(`ST/Apple/AppleTerminalView.swift#L297-L318`、`#L410-L415`)。【原始碼】
- 可以分別指定粗體與斜體字型:`setFonts(normal:bold:italic:boldItalic:)`(各字型的點數會被忽略，`ST/iOS/iOSTerminalView.swift#L311-L320`);行高可以用 `lineSpacing` 倍率調整(`ST/Apple/AppleTerminalView.swift#L280-L286`);字距 API:【未查得】。【原始碼】
- **沒有內建捏合縮放、沒有字級 API、不支援 Dynamic Type**(整個 Sources 找不到 `UIFontMetrics` 或 `adjustsFontForContentSizeCategory`)。到 v1.99.5 也還沒有。【原始碼】
- SwiftTerm #272(open)建議捏合過程中只做視覺縮放，放開才真的 resize,避免畫面閃爍。v1.99.x 有 `56d5cb3`(換字型時把 resize 延到下一個 frame,#858)和 `17ca864`(換字型時保留終端機模式，#821)。【議題】

---

## 5. SwiftTerm 本身的捲動、手勢與渲染

- iOS `TerminalView` 是 **`UIScrollView` 子類**(`ST/iOS/iOSTerminalView.swift#L54`)。本機 scrollback 用 `contentSize` 加 `contentOffset` ↔ `yDisp` 對應(`#L1584-L1611`、`#L1694-L1734`),慣性完全靠 UIScrollView 原生的 deceleration。`isScrollEnabled = false` 只停用 UIScrollView 自己的 pan;SwiftTerm 另外加的 tap 等手勢不受影響。【原始碼】
- **Purrdr 用不到這條路**:Pane 終端機的本機 scrollback 是空的。所以想要慣性，得自己做(像 Heeler 那樣),或是在 Purrdr 這一層做視覺位移。【推論】
- 內建手勢：長按 0.7 秒叫出 `UIMenuController`;單擊、雙擊(選字)、三擊(選行)以 `require(toFail:)` 串起來;另有 hover 與 pointer(`#L1137-L1170`)。進入選取後才加 `panSelectionGesture`,可以拖曳兩端、超出邊界時自動捲(`#L1036-L1135`)。【原始碼】
- 渲染：預設是 CoreGraphics／CoreText 的 `draw(_:)`(`#L1759-L1780`)。**Metal 預設關閉**,用 `setUseMetal(true)` 開啟，另有 `metalBufferingMode`;官方建議「每個 frame 重畫大部分畫面」時用 `.perFrameAggregated`(`#L126-L135`、`#L392-L423`)。【原始碼】
- 效能相關議題(都在 1.19.0 之後):【議題】
  - #766(v1.99.1):減少 main thread 往返、加上以 line 為單位的 row cache。
  - #806(v1.99.3):捲動路徑只清寫過的 cell。
  - #636(open PR):Metal 每個 frame 都重建所有可見列,`buildDrawData` 佔 25.8% CPU。
  - #879(2026-12-01 合併，還沒有 tag):iOS Metal 改用 `CAMetalLayer` 加 render loop。
  - #658(closed):多個串流 TUI 加上 CJK 時,glyph metrics 是 main thread 熱點。
  - #657(v1.99.0):iOS 單指垂直拖曳改送 wheel 回報(限速每秒 100 則),兩指留給本機 scrollback;v1.99.5 把 `panGestureRecognizer.minimumNumberOfTouches` 設成 2。#761(open PR)讓宿主關掉這個行為。
- **升級注意**:`Package.swift:41-45` 刻意停在 1.x(寫作時 1.19.0,2027-01-02 升到 1.21.0;1.21.0 的 iOS 檢視只改圖片解碼的防護,手勢與輸入法沒動)。1.99.x 是 2.0 前的破壞性系列。效能修正多半在 1.99.x,升級前要重新驗證手勢(單指或兩指的預設改變)與輸入法(#135 的輸入元件)。【現況】【推論】

---

## 6. 綜合建議(依「效益大、成本低」排序)

| # | 方向 | 依據 | 成本 | 風險 | 確定性 |
|---|---|---|---|---|---|
| 1 | **加慣性捲動**:`.ended` 時取 `velocity`,用 CADisplayLink 衰減，持續換算成列數送出;點一下停止 | Heeler(80 pt/s 啟動、0.998/ms、20 pt/s 停止、±4000 上限) | 低(只動 `Coordinator`) | 慣性會產生更多捲動訊息，**一定要和 #2 一起做**;在 vim／less 裡慣性會變成很多方向鍵 | 「沒有慣性」讀碼可確定;手感要實機調 |
| 2 | **捲動送出節流**:待送列數合併、設上限、定時分批送出、太舊就丟、有按鍵輸入時清掉待送的捲動 | Heeler PR #595 的參數(上限 12、每次 3 列/33ms、200ms 過期);herdr 每輪 render 會合併多則 scroll,frame 不會因此變少，但可以消掉佇列拖尾 | 低～中(`PaneTerminalModel` 的 outbox 前加一層;純邏輯，可以 TDD) | 分批後在 vim／less 裡一次只捲幾格，要和 #1、#3 一起調 | 機制讀碼可確定;改善幅度要量測 |
| 3 | **步距與加速**:步距設下限(T3 Code 是 max(字級×1.15, 18pt)),或依速度放大列數 | T3 Code;herdr 桌面滾輪每格 3 列 | 低 | 太靈敏時難以精準停在某一列 | 讀碼可確定 |
| 4 | **字級持久化**(加設定頁或沿用 Aa 選單，記住上次的值),考慮讓預設跟隨 Dynamic Type 或提供 ⌘+/⌘- | Heeler、T3 Code、Allymote 都持久化;Purrdr「不持久化」是沿用 herdrchat 行為規格 §6.4 的刻意決定，**值得重新檢討** | 低 | 字大時欄數少,TUI 擠(§4.2);這是使用者自己的選擇 | 讀碼可確定 |
| 5 | **捏合只做視覺縮放，放開才套用字級**(過程中用 transform,`.ended` 才設 `font`) | SwiftTerm #272;目前捏合每跨一個整數點就重算欄列，在 250ms 去抖之後 resize 主機 Pane | 低～中 | 放開時畫面會跳一下(重新排版) | 讀碼可確定 |
| 6 | **按鍵列補上 Enter、⇧Tab、^C、⌫、PgUp/PgDn** | Allymote、Heeler 的按鍵列;herdr 會把 `page_key` 依 Pane 狀態處理 | 低 | 按鍵列變長，要維持「Esc、Tab、Ctrl、Alt 不捲就看得到」的規則 | 讀碼可確定 |
| 7 | **「Select Text」sheet**:凍結當下畫面的文字讓使用者選取複製 | T3 Code;Purrdr 已經為 VoiceOver 組出畫面文字 | 低 | 只能選當下這一屏 | 讀碼可確定 |
| 8 | **跳到底部按鈕**:client 自己記「已往上捲了幾列」(近似值),不為 0 就顯示;按下時送 `page_key` down 或 `pane.scroll offset 0` | herdr `pane.scroll`／`pane.scroll_changed`(§2.1);#88 Story 19 | 中(準確版要接 socket API;HTTPS 協定要加訊息) | 近似值在 vim／less 會不準(那裡是送方向鍵，不是捲 scrollback) | 要設計 |
| 9 | **試 SwiftTerm Metal**:`setUseMetal(true)` 加上 `.perFrameAggregated` | SwiftTerm 原始碼與 #636 | 低(一行) | 1.19 的 Metal 還沒有 #766／#879 的最佳化;要驗證主題色、組字浮層、VoiceOver | **必須先量測**(Instruments 看 `draw` 耗時) |
| 10 | **點擊送 `terminal.mouse`**(點選 TUI 選項) | Allymote;herdr 依模式決定是否轉送 | 中 | 和「點擊取得焦點、叫出鍵盤」衝突，要參考 Heeler #90 的帶狀範圍規則 | 要設計 |
| 11 | **長距離回看：唯讀「歷史」檢視**,以 `pane.read recent`(ansi)載入、在本機捲(可以有原生慣性) | Allymote `history`、herdr-core `terminal.attach history`、`terminal-width-research.md` 的「文字檢視」建議 | 高(HTTPS 主機服務目前沒有 `pane.read`,見 `allymote-v0.2.48-source-analysis.md:460`) | 和即時畫面是兩種模式;agent pane 要引導到聊天 | 要設計;**不推翻 ADR-0005**(另外加一條唯讀路徑) |
| 12 | 升級 SwiftTerm 到 1.99.x／2.0 拿效能修正 | §5 | 高 | 破壞性系列，手勢預設改變，輸入法要重新驗證 | 要量測確認繪製真的是瓶頸再做 |

### 6.1 需要先實機量測的項目(只列步驟)

1. **打點分段計時**:在手勢 `.changed`、`outbox.yield`、`connection.send` 完成、frame 抵達(記 `seq`、bytes、`full`)、`feed` 完成、`draw` 前後各記時間戳(os_signpost),分別在 SSH 與 HTTPS、區網與 Tailscale 下各滑 10 秒，算出每一段的 p50／p95 與 frame 間隔。
2. **frame 有沒有跳號**:比對 `seq` 是否連續;client 看到的 `seq` 一定連續，所以改看 frame 間隔與每個 frame 捲了幾列(對照送出的列數)，判斷 herdr 有沒有因單一 render 槽位丟掉中間狀態。
3. **Instruments Time Profiler**:快速滑動時 main thread 的 `TerminalView.draw`、`buildAttributedString`、JSON 解碼與 base64 各佔多少;再開 `setUseMetal(true)` 比較一次。
4. **佇列拖尾**:快速甩動後放開，量畫面還會繼續捲多久(目前沒有節流)。
5. **字級對欄數**:iPhone 直向與橫向、iPad 各記錄 8、10、13、16、18pt 時 SwiftTerm 回報的欄列，以及 Claude Code TUI 在各欄數下能不能用。
6. **選取手勢衝突**:雙擊進入選取後再單指拖曳，確認是我們的 pan 還是 SwiftTerm 的 `panSelectionGesture` 接手，以及 frame 進來時選取是否消失。

---

## 7. 沒查到的項目

- herdr 官方 mobile app 的終端機呈現、捲動方式與字級(沒有公開原始碼，頁面沒寫)。
- Heeler 的捲動位置指示、按鍵列能否自訂、終端機字級是否跟隨 Dynamic Type。
- T3 Code 的跳到底部按鈕、縮放快捷鍵、手機版字級是否等於系統 Dynamic Type。
- Allymote 的慣性、捲動步距、跳到底部(散布檔這次沒有重讀;以前的研究也沒有記錄)。
- herdr 桌面 TUI 的捲動加速(程式碼裡找不到，判定為沒有，但沒有文件明說)。
- SwiftTerm 的 `resetFont()` 走 `resize` 時會不會發出 `sizeChanged`(Purrdr 實際上靠 `sizeChanged` 拿到新的欄列，表示會發出，但 SwiftTerm 的原始碼路徑沒有追到);字距 API。
- 所有延遲與 CPU 的實際數字(見 §6.1)。
