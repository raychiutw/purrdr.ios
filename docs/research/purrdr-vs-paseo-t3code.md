# purrdr 該向 Paseo 與 t3code 學什麼:聊天、終端機、主機設定

研究日期:2026-12-05。唯讀研究,沒有改程式碼、沒有跑 build 或測試。

purrdr 是要優化的對象,Paseo 與 t3code 是典範。比較不以 purrdr 的 ADR、DESIGN.md 或既有架構為前提,每項只比優缺點:典範哪裡做得好、purrdr 該怎麼改。

**每一條引用都在下表的最新版本上逐項讀碼驗證過。** 兩個典範先以 `gh repo sync` 同步 fork 到上游最新 `main` 再驗;purrdr 以遠端最新 ref 驗證。

| 來源 | 分支 @ commit | 備註 |
| --- | --- | --- |
| purrdr.ios | `integration/0.56.0` @ `7b262131` | 即將發版的版本;與 `master` 不同時分開寫 |
| purrdr.host | `master` @ `fc1ed49` | |
| purrdr.server | `master` @ `5dbf587` | |
| Paseo | `main` @ `360c2b0b3` | fork 已同步上游 `getpaseo/paseo` |
| t3code | `main` @ `b341950939` | fork 已同步上游 `pingdotgg/t3code`;`~/Projects/t3code` |

證據格式 `repo/路徑:行號`;`ios/` 表示 `purrdr.ios` 的 `integration/0.56.0`,`host/` 表示 `purrdr.host/host-service/service/src/`。

## 摘要

purrdr 在送出前防呆、手機終端機的尺寸與輸入法、非技術使用者的主機引導、配對碼安全上,已經比兩個典範好。差距集中在四處:

- **聊天資料來源**:purrdr 讀 Agent 寫進檔案的對話紀錄,文字整塊落地。典範直接拿 Agent 的結構化串流,可逐字顯示、精確續傳,核准與建議也有正式介面。
- **終端機狀態在誰手上**:Pane 終端機本機沒有 scrollback,捲一列就是一次往返;看不到輸入模式;登入 Shell 一斷線就消失。典範在主機端保存終端機狀態,重連時重播。
- **連得上主機的門檻**:要使用者自己搞定 Tailscale 或 SSH,每台主機也只走一條路。Paseo 有 E2EE relay,掃 QR 就能連。
- **工程守門**:沒有終端機延遲 benchmark、沒有渲染回歸檢查,協定相容規則沒有寫成一份文件。

### 跨面向 Top 建議(依價值/成本排序)

1. **送出帶 `idempotency_key`**(A2):主機已實作,app 沒有任何呼叫端帶它。只改 app。
2. **拒絕核准時附理由**(A1):主機把 deny 訊息寫死。協定加一個 optional 欄位。
3. **Pane 終端機「選取文字」**(B2):照 t3code 做原生可選取的文字 sheet。
4. **分段連線診斷**(C1):照 t3code `diagnosis.ts`,說出哪一段斷了,再給下一步。純 app。
5. **一台主機多條路徑**(C2):`alternateConnections` 欄位已有,撥號邏輯還沒用它。
6. **主機端終端機歷史 + 本機捲動 + 重連重播**(B1)。
7. **結構化的 Agent 串流**(A6):成本最高,價值也最高。
8. **免設定的遠端連線(E2EE relay)**(C3):拿掉「先裝 Tailscale」這道門檻。成本高;purrdr 不收費,免費路線以 iroh 或 Durable Object Free 做 prototype(見 C3 附錄)。

## 三方架構速覽

| 項目 | purrdr | Paseo | t3code |
| --- | --- | --- | --- |
| 和 Agent 的關係 | 觀察者:Agent 由 herdr 管理;核准只接 Claude 的 `PermissionRequest` hook(`host/permission_request.rs:1-3`)。Codex 啟動器只負責把 pane 身分交給 codex,不擁有 Agent(`host/codex_launcher.rs:1-5`) | 擁有者:daemon spawn Agent 並擁有 timeline(`paseo/docs/timeline-sync.md`「Owned history」) | 擁有者:orchestrator + event log |
| 主機端 | Rust 主機服務 + herdr plugin | Node daemon + terminal worker | Node server |
| 傳輸 | HTTPS(Tailscale Serve WSS);SSH 主機在 SSH exec 裡跑 `purrdr-host-service bridge`,協定與 HTTPS 相同(`ios/src/PurrdrHTTPS/SSHBridgeHostServiceTransport.swift:4-6`) | 直連 WS 或 E2EE relay | LAN、Tailscale、T3 Connect |
| 遠端中繼 | 無;後台只有會員、訂閱、推播、主機同步等 REST 端點(`purrdr.server/src/index.ts:117-185`) | relay 只轉 Noise NK 加密流量,可自建(`paseo/docs/relay-endpoint-security.md:12`、`docs/architecture.md:195`) | T3 Connect |
| 聊天來源 | 主機讀 Agent 對話紀錄(`host/conversation.rs`) | Provider 串流 → daemon 自有 history + epoch/seq | event-sourced 投影 |
| 終端機 | herdr 擁有 PTY;app 收 herdr 畫好的 viewport frame,用 SwiftTerm 畫 | worker 擁有 PTY,headless xterm 保存 10,000 列(`paseo/docs/terminal-worker.md:18`) | server 內 node-pty,history 5,000 行/8 MiB(`t3code/apps/server/src/terminal/Manager.ts:109-110`) |

---

## A. 聊天

最划算的兩項主機都已備好一半:冪等識別碼主機已實作,拒絕理由只差一個 optional 欄位。最大的結構差距是聊天資料來源。

### 比對表

| 子題 | purrdr(現況) | 典範 |
| --- | --- | --- |
| 資料來源 | 讀對話紀錄檔,一次落地一整個 block | Paseo:各 provider 逐段串流 → 60 ms coalescer(`paseo/docs/agent-stream-performance.md:9-12`) |
| 同步與續傳 | 快照預設 4 MiB、最大 8 MiB(`host/conversation.rs:24-25`);沒有 epoch/seq | Paseo:epoch/seq,`hasNewer` 時往後分頁補齊(`paseo/docs/timeline-sync.md:55,91`) |
| rewind / 分支 | 只過濾 `isSidechain`,主機程式碼沒有 `parentUuid`(`host/conversation.rs:159`、`host/claude_transcript.rs:233`) | Paseo rewind 把列 retire(`timeline-sync.md:40-41`);Heeler 依 `parentUuid` 只顯示目前分支(`purrdr.ios/docs/research/heeler.md:37`) |
| 串流顯示 | 有序增量 `ChatListIncrement`(`ios/src/PurrdrCore/ChatListIncrement.swift`);沒有節奏化顯示 | Paseo:到達量只決定目標,顯示速度依積壓推算(`agent-stream-performance.md`「Why the reveal is paced」) |
| 手機核准 | 核准卡 Allow Once/Deny(`ios/src/PurrdrFeatures/AgentRequestCardViews.swift:135-136`);只涵蓋 Claude Code | t3code:各 provider 的結構化核准,可附理由(`t3code/packages/client-runtime/src/state/threadRequests.ts:31-40`) |
| 拒絕附理由 | 不能。主機固定送 `"Denied from Purrdr on the phone"`(`host/permission_request.rs:13`);`PermissionChoice` 只有 `allowOnce`/`deny`/`option`(`ios/src/PurrdrCore/AgentRequestBoard.swift:12-17`) | t3code:web 與 mobile 都依 `supportsFeedback` 讓使用者附理由(`apps/web/src/components/chat/ChatComposer.tsx:4251`、`apps/mobile/src/features/threads/ThreadDetailScreen.tsx:1358`) |
| 跨 Agent 待核准 | 列表有「需要你」分區;聊天畫面看不到其他 Agent 的待核准(未找到) | t3code:子 thread 待核准浮到 parent composer 上方(`t3code/apps/mobile/src/features/threads/ChildThreadApprovals.tsx:66`) |
| 離線送出 | Keychain、每主機 30 則、10 分鐘(`ios/src/PurrdrAgentFeatures/OfflineQueue.swift:72-74`、`OfflineQueueStorage.swift:3`);重連後比對 pane/workspace/session,失敗分 5 種原因(`OfflineQueue.swift:8-20`) | t3code:schema v4 outbox,退避最多 16 秒(`t3code/apps/mobile/src/state/thread-outbox-model.ts:38-39`) |
| 冪等 | 主機支援 `idempotency_key`,保留 24 小時、最多 1,000 筆(`host/accepted_requests.rs:21-27`);**app 除了產生的協定型別外,沒有任何呼叫端帶它** | Paseo `clientMessageId`;t3code outbox |
| 工具輸出 | 摘錄 4,000 字、shell 20,000 字(`host/message_text.rs:8`、`host/claude_transcript.rs:15-19`);協定沒有讀取完整輸出的請求 | t3code:輸出不走 orchestration event,只有展開的列才收(`t3code/apps/server/src/orchestration-v2/CommandOutputHub.ts:29`) |
| Prompt suggestion | 從 Pane 畫面的 dim 文字辨識,已排除 session 開頭的 `Try "…"` 範例(`ios/src/PurrdrCore/PromptSuggestion.swift:3-15`) | t3code:Claude SDK 的 `promptSuggestions` 事件(`ClaudeAdapterV2.ts:2745`),Tab 接受(`usePromptSuggestion.ts:52`) |
| 對話搜尋 | 對話內搜尋,範圍是已載入或手機快取的訊息(`ios/src/PurrdrFeatures/ConversationSearchField.swift:5`) | t3code:伺服器端 FTS5 跨對話搜尋(`t3code/apps/server/src/orchestration-v2/messageSearchIndex.ts`) |
| 引用回覆 | 未找到 | t3code:選取文字變成 composer 的 Cite chip(`t3code/apps/web/src/components/chat/AssistantSelectionToolbar.tsx`) |

### 值得學

**A1. 拒絕核准時附理由(t3code)**
- **典範**:`sendApprovalFeedback` 在 provider 支援 feedback 時,把使用者的文字當成 `decline` 的理由送出(`threadRequests.ts:31-40`)。
- **為什麼好**:只回「拒絕」,Agent 不知道往哪改。附上「不要動 X,改用 Y」一步導回正軌,不必切到終端機打字。
- **purrdr 現況**:主機寫死 deny 訊息;app 沒有 reason 欄位。purrdr 自己的實測已確認 Claude 在 `deny` 帶訊息時會繼續這一輪(`ios/docs/adr/0020-…:55`)。
- **怎麼改**:schema 的 permission 回答加 optional `message`,`permission_request.rs` 有帶就用;app 加 `PermissionChoice.deny(message:)` 與「拒絕並說明」;核准等待中在輸入列送出的文字直接當 deny 理由。

**A2. 送出帶冪等識別碼(Paseo、t3code)**
- **典範**:Paseo 每則送出帶 `clientMessageId`(`paseo/packages/protocol/src/agent-types.ts`);t3code outbox 每則持久化、依序送出、失敗退回草稿。
- **為什麼好**:手機最常見的是「送出後斷線,不知道主機收到沒」。有識別碼就能自動重送,Agent 不會收到兩次。
- **purrdr 現況**:主機已實作,同一識別碼重送回第一次的結果(`host/connection.rs:482-522`)。app 的 `QueuedPrompt.id` 只在本機用(`OfflineQueue.swift:21`),無法確認時只能標成 `mayHaveBeenSent` 交給使用者判斷(`OfflineQueue.swift:202`)。
- **怎麼改**:`SendPipeline` 進管線時產生識別碼,與 `QueuedPrompt` 一起存;`agent.prompt`、`agent.start` 帶上它;收到 `request.accepted` 標「已送達」,斷線後用同一識別碼自動重送;佇列改成每個對話依序送出、指數退避。

**A3. 長輸出展開時才取全文(t3code)**
- **典範**:指令輸出另走一條,只有展開的列訂閱,先送尾段再送增量(`CommandOutputHub.ts:29-35`)。Heeler 展開時依位移重讀,最多 1 MiB。
- **為什麼好**:失敗的測試訊息常在第 4,000 字之後,現在只能去開終端機。
- **怎麼改**:主機在工具結果帶 `truncated` 與不透明的來源位置,另加分頁讀取請求(上限 1 MiB,照樣遮蔽機密);app 展開時才請求。

**A4. rewind 後只顯示目前分支(Paseo、Heeler)**
- **為什麼好**:Claude Code 的 `/rewind` 不刪 JSONL 舊行,不過濾的話,放棄的回答和新回答排在一起。
- **怎麼改**:主機快照時從最後一行沿 `parentUuid` 回溯出目前這條鏈;增量時新行的 parent 不是鏈尾就送 `reset`;加進共用案例 `protocol/*-cases.json`。

**A5. 串流節奏化顯示(Paseo)**
- **典範**:一大段同時到達時加速追上,不會整段跳出。
- **怎麼改**:只對正在生成的最後一則訊息,在 `ChatListIncrement` 之後加一層 reveal;先確認逐步長高不會打亂 UICollectionView 的列高快取。做了 A6 之後價值更高。

**A6. 結構化的 Agent 串流(Paseo、t3code)**
- **典範**:自己啟動 Agent,拿 SDK 或 app-server 的逐段事件;逐字串流、核准、提問、prompt suggestion 都是正式事件。Paseo 再加 epoch/seq 精確續傳。
- **為什麼好**:回覆一字一字出現;斷線後從序號續傳,不必重送最多 8 MiB 快照;核准不靠 hook 或讀畫面,各種 Agent 都適用;prompt suggestion 不必辨識畫面。
- **purrdr 現況**:對話紀錄檔是唯一來源;權限核准只接 Claude 的 hook(`host/permission_request.rs:1-3`),Antigravity 只有靠送鍵回答的提問(`host/agent_requests.rs:55`)。
- **怎麼改**:主機服務加「由主機啟動並擁有 Agent」模式(Claude Agent SDK、`codex app-server`);對話事件帶每對話遞增序號,app 從序號續傳;對話紀錄讀取保留給非主機啟動的 Pane;手機端改存可續傳 replica。成本最高,先釐清「在電腦前同一個 session 繼續打字」的使用方式。

**A7. 其他 Agent 的待核准浮到目前聊天(t3code)**
- **怎麼改**:`AgentRequestsModel` 已是整台主機的看板。在聊天輸入列上方加「另有 N 個 Agent 等你」,點開就地回答。

**A8. 引用回覆(t3code,次要)**:長按 Agent 訊息 →「引用」,送出時轉成 `>` 引用。只改 app。

### purrdr 要保留的(比典範好)

- **送出管線**:機密偵測 → 做完再送 → 撤回倒數 → 離線佇列(`ios/src/PurrdrAgentFeatures/SendPipeline.swift:89-92`)。兩個典範都沒有送出前的防呆。
- **離線佇列驗證**:補送前檢查同一 session、排隊未滿 10 分鐘,失敗分 5 種原因。
- **「你離開期間」分隔線**:離開超過 15 分鐘回來,顯示「你離開期間 · N 輪 · 工作 M 分鐘」並可收合(`ios/src/PurrdrAgentFeatures/AwaySummary.swift:4-5`)。
- **提問卡**:一次一題、勾選只在本機、最後整組送出(`ios/src/PurrdrAgentFeatures/QuestionAnswerSession.swift:4`)。
- **對話內搜尋**:離線時也能搜手機快取的內容。

### 建議排序

1. **A2 冪等識別碼**:價值高,成本低(主機已完成)。
2. **A1 拒絕附理由**:價值高,成本低。
3. **A4 rewind 分支過濾**:價值中高,成本低到中。
4. **A7 跨 Agent 待核准**:價值中高,成本低到中。
5. **A6 結構化串流**:價值最高,成本最高;A3、A5 在它之後做效益更大。

---

## B. 終端機

主機端沒有保存終端機狀態,是 purrdr 終端機體驗最大的落差:捲動要往返、重連看不到斷線期間的輸出、登入 Shell 斷線即消失。

### 比對表

| 子題 | purrdr(現況) | 典範 |
| --- | --- | --- |
| scrollback | 本機 scrollback 是空的,滑動送 `terminal.scroll`(`ios/src/PurrdrAgentFeatures/PaneTerminalModel.swift:118-119`);每列一則,依節拍限量送出、過期丟棄(`:350-372`) | Paseo:worker 保存 10,000 列,用 serialize addon replay(`paseo/docs/terminal-worker.md:18`);t3code:5,000 行/8 MiB(`Manager.ts:109-110`) |
| 重連 | 開新連線,收當下 viewport 的 frame,不重播 | Paseo 重播歷史與輸入模式 |
| `seq` | 收到 frame 直接畫,不檢查斷號(`PaneTerminalModel.swift:256-262`) | t3code:ACK 窗 8 塊/64 KiB,佇列超過 8 MiB 改送 snapshot(`t3code/apps/server/src/terminal/OutputProtocol.ts:16-17,143`) |
| 輸入模式 | 登入 Shell 依 DECCKM 送 SS3/CSI(`ios/src/PurrdrCore/TerminalKey.swift:5,36`);Pane `seesProgramModes = false`(`PaneTerminalModel.swift:120`);Kitty:未找到 | Paseo:input-mode tracker 保存 Kitty、Win32 等模式,與輸出一起 commit(`terminal-worker.md:18`) |
| 選取/複製 | 沒有自己的選取 UI | t3code:長按選單「Select Text」(`t3code/apps/mobile/modules/t3-terminal/ios/T3TerminalView.swift:534`) |
| 登入 Shell 斷線 | 掛斷關閉 PTY、主機送 SIGHUP;斷線後文案是「Reconnect to start again」(`ios/src/PurrdrFeatures/LoginShellModel.swift:77,128`) | Paseo:PTY 在 worker,撐過 daemon 重啟與升級(`terminal-worker.md:3`) |
| 非 Agent 活動 | 看不到 `npm test` 是否在跑 | t3code:每秒查程序表得出 `hasRunningSubprocess`(`Manager.ts:115,279`) |
| 命名 | `setTerminalTitle` 是空實作(`ios/src/PurrdrFeatures/PaneTerminalView.swift:795`);不能手動改名 | Paseo:OSC 標題 + 手動改名 |
| 渲染回歸 | 只有組字相關測試(`tests/PurrdrCoreTests/TerminalCompositionLayoutTests.swift`) | Paseo:grapheme 排版回歸測試(`paseo/docs/terminal-rendering.md:13`) |
| 效能量測 | `purrdr.host/scripts`、`purrdr.ios/scripts` 都沒有延遲 benchmark | Paseo `scripts/benchmark-terminal-latency.ts`;t3code transfer budget |

### 值得學

**B1. 主機端保存終端機歷史,手機本機捲動、重連重播(Paseo、t3code)**
- **典範**:Paseo worker 用 headless xterm 保存 10,000 列,重連時 serialize replay,帶上游標、滑鼠編碼與輸入模式(`terminal-worker.md:18`)。
- **為什麼好**:本機原生捲動、有慣性;收訊差也能往回看;重連看得到斷線期間的輸出。
- **怎麼改**:主機服務對每個開著的 Pane 維護 headless terminal model(`alacritty_terminal` 或 `vt100` crate),吃 herdr 輸出;協定加 `pane.terminal.replay`,64 KiB 分塊加結束標記;app 讓 SwiftTerm 保留本機 scrollback,單指滑動改本機捲動,alternate screen 仍把滾輪送給程式。

**B2. Pane 終端機「選取文字」sheet(t3code)**
- **為什麼好**:手機上最常做的是複製錯誤訊息,在格子上拖選很難操作。
- **怎麼改**:長按 → `UIMenu` →「選取文字」→ sheet 裡放唯讀等寬 `UITextView`;文字先取主機 `pane.read`,做了 B1 後改用本機 buffer;登入 Shell 直接取 SwiftTerm buffer。

**B3. 登入 Shell 撐過斷線(Paseo)**
- **為什麼好**:iOS 進背景幾十秒就斷 socket,切出去回個訊息,shell 和裡面跑的指令就沒了。
- **怎麼改**:登入 Shell 改由主機服務開 PTY 並持有(或交給 herdr 開隱藏 Pane),app 只 attach/detach,重連用 B1 重播;閒置逾時或手動關閉才結束。

**B4. Pane 終端機追蹤輸入模式(Paseo)**
- **為什麼好**:方向鍵、Home/End、修飾鍵組合送對編碼;需要 Kitty 協定的 TUI 才收得到 Shift+Enter。
- **怎麼改**:B1 的 headless model 本來就解析模式,把變動推給 app;Pane 的 `seesProgramModes` 改為 true;`TerminalKey` 補 Kitty 鍵盤協定。

**B5. 可重跑的終端機延遲量測(Paseo)**:在 `purrdr.host` 放腳本,對 shell Pane 送 N 次按鍵,量輸入到回顯 frame 的 p50/p95,HTTPS 與 SSH 各一組;主機 frame 佇列容量 32(`host/connection.rs:326`)等參數調整時拿來比較。

**B6. 渲染固定案例檢查(Paseo)**:把已錄的 herdr frame fixture(`purrdr.host/fixtures/herdr-0.9.5/`)餵進 SwiftTerm headless `Terminal`,斷言格子內容與中日文、emoji 寬度。

**B7. 非 Agent 指令的「在跑/跑完」(t3code)**:herdr 0.9.5 已提供 `pane.process_info`,回前景程序群組與 shell pid,app 已用它判斷 pane 是否回到 shell(`ios/src/PurrdrCore/HerdrClient.swift:242`)。主機服務定期查 shell Pane 的前景程序,轉成工作中/閒置,沿用既有分區與推播。成本比自己查程序表低。

**B8. 小項**:畫面按鍵列的方向鍵加長按重複(目前只有實體鍵盤會重複,`ios/src/PurrdrFeatures/TerminalTextInputView.swift:182,205`);終端機方塊手動改名;`seq` 斷號在 debug build 加 assert。

### purrdr 要保留的(比典範好)

- **PTY 尺寸**:顯示時持有手機尺寸,離開或進背景就送 release、Pane 還原原尺寸(`ios/DESIGN.md:138`、`PaneTerminalModel.swift:177-191`)。Paseo 沒有 release。
- **鍵盤升降不改格數**(`PaneTerminalModel.swift:121`)。Paseo 每次鍵盤升降都送 resize。
- **組字**:實作 `UITextInput`,組字期間不送字(`TerminalTextInputView.swift:8,258`)。Paseo 靠 diff,會送出 DEL 和注音符號。
- **登入 Shell 依 DECCKM 送方向鍵**。
- **按鍵列**有 `/ | ~`、Home 等鍵(`PaneTerminalView.swift:276-280`)。
- **OSC 52** 寫剪貼簿前先問使用者(`PaneTerminalView.swift:132,790`)。

### 建議排序

1. **B2 選取文字**:價值高,成本低到中。
2. **B1 主機端歷史 + 本機捲動 + 重播**:價值高,成本中到高;B3、B4 建立在它上面。
3. **B3 登入 Shell 撐過斷線**:價值高,成本中(依賴 B1)。
4. **B7 指令在跑/跑完**:價值中,成本低(herdr 已提供資料)。
5. **B5 延遲量測**、**B6 渲染固定案例**:價值中,成本低。

---

## C. 環境/主機設定

purrdr 的引導與配對安全已比典範好;要補的是連線失敗時的分段診斷、一台主機多路徑,以及拿掉 Tailscale 門檻的 relay。

### 比對表

| 子題 | purrdr(現況) | 典範 |
| --- | --- | --- |
| 遠端連線門檻 | 要先設定 Tailscale(Serve 或 SSH)或 OpenSSH;新增主機引導有 17 種步驟(`ios/src/PurrdrFeatures/AddHostGuideModel.swift:42`) | Paseo:`paseo daemon pair` 出 QR,手機掃描後經 E2EE relay 連線 |
| 一台主機多路徑 | `alternateConnections` 欄位已有,只用在主機合併與編碼(`ios/src/PurrdrCore/HostConfiguration.swift:92,128`),撥號邏輯沒用它 | Paseo:多個 candidate 量延遲,連續 3 次快 35% 以上才切換(`paseo/packages/app/src/runtime/host-runtime.ts:262-265`);t3code:每 60 秒檢查更好的路徑、失敗冷卻 5 分鐘(`supervisor.ts:95-102`),可重排順序(`registry.ts:153`) |
| 失敗診斷 | `HostErrorText` 依錯誤種類給一句話與下一步;沒有逐段檢查 | t3code:歸到路徑上某一段,給 headline、steps(`t3code/packages/client-runtime/src/connection/diagnosis.ts:27-29,67`) |
| 新裝置核准 | 有效配對碼直接發權杖 | t3code:已連線裝置跳出「Approve only if it shows code X」(`ConnectDeviceApprovalCoordinator.tsx:244`) |
| 主機身分 | SSH:TOFU + pin(`ios/src/PurrdrSSH/SSHHostChannel.swift:49`)。HTTPS:沒有憑證或公鑰 pin;主機 ID 只用來認出同一台主機(`host/host_id.rs:1-3`) | Paseo:釘選主機身分,變更時顯示「Host identity changed」並列指紋(`paseo/packages/app/src/i18n/resources/en.ts:2239-2248`) |
| Guest 存取 | 未找到 | t3code:單一連結、24 小時過期(`t3code/docs/user/guest-links.md:11`) |
| 協定相容 | 0.55 協定凍結在 `protocol/compat/0.55/`,有 `legacy_app.rs`;Swift 型別 30 個 enum 遇到不認得的值落到 `.unrecognized`;不認得的頂層訊息略過,有請求識別碼就讓該請求失敗(`ios/src/PurrdrHTTPS/HostServiceSession.swift`)。規則沒有寫成一份文件(`purrdr.host/docs/` 只有 adr、agents、research、Windows 疑難排解) | Paseo:`docs/protocol-compatibility.md` 寫明協定契約與功能契約,`packages/protocol/tests/validation/evolvability.test.ts` 稽核 schema |
| 主機服務更新 | app 內更新(`ios/src/PurrdrFeatures/HostServiceStatusModel.swift:26,49`);主機自動更新、分頻道(`purrdr.host/docs/adr/0001-update-channels.md`) | t3code:從 client 更新過舊主機(`outdatedHostUpdate.ts`) |

### 值得學

**C1. 分段連線診斷(t3code)**
- **典範**:`diagnosis.ts` 用 `locate()` 把錯誤歸到路徑上的某一段,產生 headline 與步驟。
- **為什麼好**:使用者馬上知道要在手機、網路還是主機上處理。
- **purrdr 現況**:SSH 主機的路徑是手機 → Tailscale → sshd → 主機服務 → herdr。主機服務沒在跑時橋接以結束碼 3 結束(`host/host_bridge.rs:14`),畫面上只是另一種錯誤。
- **怎麼改**:`PurrdrCore` 加純函式 `ConnectionDiagnosis`,輸入連線方式與錯誤,輸出每段狀態(正常/失敗/未知)、headline 與附可拷貝指令的步驟;`HostErrorText` 與新增主機引導的 `failureReminders`(`AddHostGuideModel.swift:815`)共用;斷線原因收進可展開的進階資訊。

**C2. 一台主機多條路徑(Paseo、t3code)**
- **為什麼好**:在家走 HTTPS 最快,公司擋 HTTPS 但 SSH 通。現在要加兩台主機再手動切換。
- **怎麼改**:撥號時依 `connections`(`[connection] + alternateConnections`)順序嘗試,認證失敗與 host key 變更不換路;連上後定期探測更優先的路徑,通了才切換、不拆現有連線,失敗的路徑加冷卻(照 t3code 60 秒/5 分鐘);主機首頁顯示「目前經 SSH」並可重排。

**C3. 免設定的遠端連線:E2EE relay(Paseo)**
- **典範**:relay 只轉送 Noise NK 加密流量,看不到內容,可自建。
- **為什麼好**:Tailscale 的帳號、安裝、Serve 設定是新使用者最大的門檻,也是新增主機引導那麼長的原因。relay 可做到「電腦跑一行指令、手機掃 QR」。
- **怎麼改**:主機服務以配對時交換的公鑰做端對端加密,公鑰同時當主機身分釘選(C5);relay 當 C2 多路徑的最後一條。relay 協定不綁平台,以獨立服務部署,不放進 `purrdr-backend`。purrdr 不收費,所以前提是 purrdr 自己不付錢,選項見下方 C3 附錄。

**C3 附錄:免費 relay 選項(官方文件,2026-12-05 查)**

典範的經驗:
- **Paseo**:原本用 Cloudflare Durable Object,issue #1330 回報兩個問題:閒置約 100 秒就以 1001 斷線;冷喚醒超過 10 秒,握手逾時。2026-07-11 起正式流量改走 Fly 上的 Elixir 服務(`getpaseo/paseo-relay`,commit `5ae53c7e5`);`relay.paseo.sh` 仍是 Cloudflare Worker,轉送到 `paseo-relay-next.fly.dev`(`packages/relay/wrangler.toml`)。官方沒寫換掉的原因,成本考量只出現在程式註解(`cloudflare-adapter.ts:5`、`relay-transport.ts:220-221`)。
- **t3code**:每台主機開一條 managed Cloudflare Tunnel,主機要跑 `cloudflared`;Worker 只當 broker,不在資料路徑上。TLS 在 Cloudflare 解開,所以不是 E2EE。

| 選項 | 費用誰付 | 官方文件寫的 | 對 purrdr 的問題 |
| --- | --- | --- | --- |
| **Tailscale**(現況) | 使用者,免費 | 個人方案 6 位使用者、裝置不限,限非商業用途;Funnel 所有方案可用,仍是 beta,只能開 443/8443/10000,頻寬上限沒公布數字 | 要裝、要登入。Funnel 也許能讓手機不必裝 Tailscale,但 TLS 在哪一端解開還沒驗 |
| **Durable Object Free + Hibernation API** | purrdr,額度內 0 元 | 休眠時連線保留;閒置 10 秒休眠;協定 ping 自動回 pong,不喚醒 DO、不計費;每天 100k request(進來的訊息 20:1 計)與 13,000 GB-s(休眠不計);送出的訊息免費;**超額直接回錯誤,不收費**;部署新版時已休眠的連線保留,Cloudflare 更新 runtime 時斷線 | 額度由全體使用者共用;Paseo 實際遇到的 100 秒斷線與文件寫的對不上,要先做 prototype 實測;Free 方案每則訊息的 CPU 上限,文件一處寫 10 ms、一處寫 30 秒 |
| **Cloudflare Tunnel** | 看是誰的帳號 | 每帳號最多 1,000 條 tunnel,超過要用 Tunnels for Platforms;公開 hostname 要把網域 zone 放到 Cloudflare;Quick Tunnel 只限測試(同時最多 200 個處理中的請求、不支援 SSE)。是否免費、頻寬怎麼算,讀到的頁面沒寫 | 用 purrdr 的帳號,使用者過千就卡住;用使用者自己的帳號,使用者要有網域,門檻比 Tailscale 還高;不是 E2EE |
| **iroh(P2P)** | 直連免費;relay 走公共的免費,自架或 Pro 方案要付錢 | iOS 有官方 Swift 綁定(SwiftPM、xcframework);約九成網路環境能打洞直連,直連流量不算 relay 流量;relay 讀不到內容;n0 公共 relay 免費,但只建議開發與測試用,有限流、沒有 uptime 保證;Pro 方案每月 $19;可自架(`iroh-relay`,需要網域與 80/443 port) | iOS 背景行為文件沒寫;要換掉現有傳輸層。好處是 Rust host 配 Swift app 正好合用,E2EE 也不用自己做 |
| **免費 VM 自架 relay** | purrdr,0 元 | Oracle Always Free:Arm 2 OCPU、12 GB、每月對外流量 10 TB,但 7 天內 CPU 與網路使用率都低於 20% 就會被收回;GCP e2-micro 每月對外流量只有 1 GB;Fly 綁卡後每月 $5 額度,超過就整月從第一分錢計費;Render 閒置 15 分鐘休眠;AWS 新帳號只有 6 個月 | 只有 Oracle 撐得起,但要當成隨時可能被收回的機器 |

**定案(2026-12-05)**:功能名稱 **Relay Mode**,先用 **Durable Object Free + Hibernation API** 實作,只開放給會員,預設關閉,由營運者在資料表裡逐一開啟。
- **開關**:照 `members.daily_push_limit`(`migrations/0010_push_daily_limit.sql`)的做法,在 `members` 加一個欄位,`relay_mode INTEGER NOT NULL DEFAULT 0 CHECK (relay_mode IN (0, 1))`,營運者用 `UPDATE members SET relay_mode = 1 WHERE id = ?` 開啟。relay 只認會員存取權杖,欄位為 0 就拒絕。
- **為什麼預設關閉**:Free 方案額度由全體使用者共用,超額會讓所有人的 relay 當天失效;逐一開啟可以控制用量,也方便先實測 Paseo 遇過的 100 秒斷線。
- **沒開的人**:看不到 Relay Mode,照舊用 Tailscale 與 SSH。
- **公司網路**:relay 對公司主機來說是一條長時間連到 Cloudflare、內容加密的連線,監控容易標記;要用在公司主機,使用者得自己先問 IT。
- iroh 留作之後的選項;Tailscale Funnel 能否讓手機不必裝 Tailscale,仍值得花半天驗證。

**C4. 協定相容規則寫成一份文件(Paseo)**
- **為什麼好**:app 與主機服務分開發行,新舊混用是常態;規則寫成一份,新加入的人和 agent 才看得到全貌。
- **purrdr 現況**:機制已齊(凍結協定、相容測試、enum `.unrecognized`、略過未知訊息),只缺文件。
- **怎麼改**:在 `purrdr.host/docs/` 寫短文件,連到 `protocol/compat/0.55/`、`legacy_app.rs` 與 Swift 端的 `.unrecognized` 慣例;再加一個像 Paseo `evolvability.test.ts` 的 schema 稽核,擋下 required 欄位的新增。

**C5. HTTPS 主機身分釘選(Paseo)**:主機服務首次啟動產生金鑰對,`welcome` 帶公鑰與挑戰簽章;app 首次配對記下公鑰,之後不符就擋,沿用 SSH 的身分確認畫面;與 C3 共用同一把金鑰。

**C6. 新裝置核准與 guest 連結(t3code,次要)**:配對碼兌換後權杖先進 pending,已連線裝置收到推播比對驗證碼後核准;guest 連結做成唯讀、單一對話、有期限的權杖。

### purrdr 要保留的(比典範好)

- **新增主機引導**:一頁一件事,依作業系統給可拷貝指令,失敗時依先前選擇給提醒。
- **Demo 模式**:導覽頁「Start Demo Mode」與設定裡的開關(`ios/src/PurrdrDemo/`)。
- **配對碼**:5 分鐘、猜錯 5 次全部作廢、可設唯讀、constant-time 比對(`host/device_store.rs:17-20,170`)。Paseo 的配對 offer 是靜態且永久有效。
- **已配對裝置**:可逐台撤銷,唯讀裝置不能撤銷別人(`ios/src/PurrdrFeatures/PairedDevicesSection.swift:4,18-19`)。
- **主機在線心跳**:每 5 分鐘一次,睡眠前先回報,沒人需要時停止送(`host/host_heartbeat.rs:1-9`)。
- **回前景重連**:背景超過保留時間就直接丟棄重撥、對每台主機預先撥號,不跑喚醒探測;沒超過就沿用連線(`ios/src/PurrdrFeatures/HostConnectionManager.swift:88-100`)。
- **主機服務更新**:自動更新、分頻道,加上 app 內更新。
- **協定範例由 Swift 與 Rust 兩邊驗證**(`tests/PurrdrCoreTests/HostServiceProtocolExampleTests.swift:5-6`)。Paseo 沒有跨語言的契約測試。

### 建議排序

1. **C1 分段診斷**:價值高,成本低到中。
2. **C2 多路徑**:價值高,成本中(欄位已有)。
3. **C4 相容文件 + schema 稽核**:價值中,成本低。
4. **C3 E2EE relay**:價值高,成本高;做的話與 C5 一起排,先用 iroh 或 Durable Object Free 做 prototype。
5. **C5 HTTPS 身分釘選**:價值中,成本中。

---

## 先前比對報告對 purrdr 的描述更正

| 先前說法 | 實際現況 |
| --- | --- |
| 背景 >60 秒做喚醒探測 | 背景超過保留時間就直接丟棄重撥,不跑探測(`HostConnectionManager.swift:88-90`) |
| 方向鍵寫死 CSI | 登入 Shell 依 DECCKM 切換;只有 Pane 終端機看不到模式 |
| 依 OS 顯示可複製的更新指令 | 有 app 內更新 |
| iOS 核准 UI 未找到 | `integration/0.56.0` 已有核准卡 |
| 每主機一種連線方式 | 已有 `alternateConnections` 欄位,只是撥號還沒用 |
| 事件日誌仍是計畫 | 已取消,主機啟動時刪除舊日誌(`host/retired_journal.rs:1`) |
| 沒有對話搜尋 | 有對話內搜尋(#781),範圍是已載入或快取的訊息 |
| prompt suggestion 無法區分 session 開頭的範例 | 已排除 `Try "…"` 範例(`PromptSuggestion.swift:13`) |
| Swift 解碼遇到未知種類整則失敗 | 30 個 enum 有 `.unrecognized` 退路;只有未知頂層訊息會略過 |

## 來源

程式碼的部分全部取自本機原始碼與各 repo 自帶文件,版本見開頭表格。

C3 附錄引用的外部官方文件(2026-12-05 讀取):
- Cloudflare Durable Objects:[WebSockets](https://developers.cloudflare.com/durable-objects/best-practices/websockets/)、[lifecycle](https://developers.cloudflare.com/durable-objects/concepts/durable-object-lifecycle/)、[code updates](https://developers.cloudflare.com/durable-objects/deployments/durable-objects-code-updates/)、[pricing](https://developers.cloudflare.com/durable-objects/platform/pricing/)、[limits](https://developers.cloudflare.com/durable-objects/platform/limits/)
- Cloudflare Tunnel:[account limits](https://developers.cloudflare.com/cloudflare-one/account-limits/)、[routing](https://developers.cloudflare.com/tunnel/concepts/routing/)、[Quick Tunnels](https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/)、[API 建立 tunnel](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/get-started/create-remote-tunnel-api/)
- Tailscale:[pricing](https://tailscale.com/pricing)、[free plans](https://tailscale.com/kb/1154/free-plans-discounts)、[Funnel](https://tailscale.com/kb/1223/funnel)
- iroh:[relays](https://docs.iroh.computer/concepts/relays)、[Swift](https://docs.iroh.computer/languages/swift.md)、[self-hosted relay](https://docs.iroh.computer/iroh-services/relays/self-hosted.md)、[pricing](https://www.iroh.computer/pricing)
- 免費 VM:[Oracle Always Free](https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier_topic-Always_Free_Resources.htm)、[GCP Free Tier](https://docs.cloud.google.com/free/docs/free-cloud-features)、[Fly Free plan](https://docs.fly.io/about/free-plan)、[Render free](https://render.com/docs/free)、[AWS Free](https://aws.amazon.com/free/)
