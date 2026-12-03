# 對話傳送與事件日誌：同類系統怎麼做，Purrdr 該不該留日誌

日期:2026-12-03。研究範圍：raychiutw/purrdr.host#158 的協定設計。只讀原始碼、規格與官方文件，未改程式碼。

查證版本(下文連結都指向這些 commit):

| 來源 | commit／版本 |
|---|---|
| T3 Code `pingdotgg/t3code` | `4fec70c4` |
| Codex `openai/codex` | `c8fa4de4` |
| Happy `slopus/happy` | `d57625f3` |
| ACP `agentclientprotocol/agent-client-protocol` | `c2e6d277` |
| OpenHands agent server `OpenHands/software-agent-sdk` | `b9b1aa1e` |
| Claude Code | code.claude.com 文件，2026-12-03 讀取 |
| Purrdr | host `4c8c56c`、ios `batch/056-migrate` `f984a9e6`(引用自盤點筆記 `158/facts.md`) |

## 摘要

1. 自己存一份事件日誌的系統，都是因為**自己就是對話的擁有者**(T3 Code 是 orchestrator、OpenHands 的事件檔就是 agent 狀態)，或者**手機和主機之間隔著中繼伺服器**(Happy、Claude Code Remote Control)。Purrdr 兩個條件都不成立：它是觀察者，對話紀錄檔是 agent 自己寫的，而且是直連。
2. 對話紀錄檔本身就是持久來源的系統(Codex app-server)，做法是「讀來源檔 + 增量」，頂多加一份**可以重建的 SQLite 投影**當索引，不另存日誌，使用者也看不到保存期限設定。
3. 連 T3 Code 的事件日誌也只留約 1 天、續傳最多 128 筆，超過就改送快照。歷史從投影(read model)讀，不從日誌讀。斷線續讀靠的是「快照 + 游標 + 補不到就重送快照」這個模式，用不著長期日誌。
4. Purrdr 日誌目前做到的(續讀、手機副本、搜尋、修正)都能從「來源檔 + 不透明游標」得到。Claude Code 預設 30 天後刪掉對話紀錄，和日誌預設的 30 天一樣，所以預設設定下日誌也沒有多保存什麼。
5. 建議：**刪除事件日誌**，把核心聊天通道做成一個深模組(開啟取快照、跟隨收增量、往前分頁，游標不透明，游標失效就重送快照)。真的需要「來源刪掉後還要留著」，再另外做成封存功能，和聊天通道分開。

## 各系統對照表

| 面向 | T3 Code | Codex app-server | Claude Code(SDK／Remote Control) | Happy | OpenHands agent server | ACP(規格) | **Purrdr 現況** |
|---|---|---|---|---|---|---|---|
| 和 agent 的關係 | 擁有者：自己啟動 provider、決定事件 | agent 本身 | agent 本身 | 包裝 CLI、讀 JSONL 或 SDK 串流 | agent 本身 | 協定：client ↔ agent | **觀察者**：讀 agent 寫的檔案 |
| 送給 client 的格式 | 已解析事件與投影 | 已解析的 `ThreadItem` | SDK 訊息物件；`stream-json` 每行一個事件 | 已解析的 session-protocol 事件(加密) | 已解析事件(envelope) | 已解析的 `session/update` | 原始行(window/follow)+ 已解析(journal) |
| 快照 + 增量 | 有：`snapshot` + `event` | `thread/read` + item 通知 | `getSessionMessages` + 串流 | HTTP 讀 + Socket.IO `update` | 從游標起送歷史再接即時 | `session/load` 重播後接即時 | window + follow；journal 往後讀 |
| 續傳游標 | 每筆事件的 `sequence`；`afterSequence` | 沒有通知序號；靠 resume 和重讀 | session id | 每個 session 的 `seq`；`after_seq` | 事件檔索引 `seq`；`after_seq` | v2 `replayFrom`(目前只有 `start`) | journal `seq`;window 用 byte `end` |
| 游標失效 | 送快照(超過 128 筆、被修剪或位元組超標) | 重讀 | — | 從頭或往前讀 | 從頭讀(`-1`) | 整份重播 | journal 回 reset |
| 往前分頁 | 有：不透明 `historyCursor` | 有：`thread/turns/list`、`thread/items/list` | 讀檔 | 有：`before_seq` | 依索引分頁 | 無 | window 有;journal **沒有** |
| 另存日誌或資料庫 | SQLite：事件(約保留 1 天)+ 投影(長期) | rollout JSONL 為準 + **可重建**的 SQLite 投影 | 本機 JSONL 為準;Remote Control 時 Anthropic 伺服器另存一份 | 伺服器 Postgres 存加密訊息 | 每個事件一個 JSON 檔，就是 agent 狀態本身 | 不規定；RFD 提到 proxy 可自己存 | 主機 journal(30 天、可關) |
| client 離線 | 手機 SQLite 快取投影與游標 | — | — | 未查證 | — | — | 手機副本(設計中) |
| 搜尋 | 伺服器 SQLite FTS5 | 串流搜尋 thread | — | — | 伺服器端 | — | 設計中(手機副本) |

## 逐系統證據

### 1. T3 Code

**定位**:T3 Code 自己執行 provider,事件是自己決定的，不是去觀察別人寫的檔案。「Server owns provider processes, terminals, Git, checkpoints, durable state」([`docs/internals/01_architecture.md:10-11`](https://github.com/pingdotgg/t3code/blob/4fec70c4/docs/internals/01_architecture.md#L10-L11))。Provider 原生協定在 adapter 邊界就轉成 T3 的事件([`docs/internals/03_providers.md:3-5`](https://github.com/pingdotgg/t3code/blob/4fec70c4/docs/internals/03_providers.md#L3-L5);adapter 在 [`apps/server/src/orchestration-v2/Adapters/`](https://github.com/pingdotgg/t3code/tree/4fec70c4/apps/server/src/orchestration-v2/Adapters)，有 Claude、Codex、Antigravity)。

**原始紀錄還是已解析事件**:只送已解析的。串流項目只有 `synchronized`、`snapshot`、`event` 三種，`event` 帶 `sequence`([`packages/contracts/src/orchestrationV2.ts:4642-4665`](https://github.com/pingdotgg/t3code/blob/4fec70c4/packages/contracts/src/orchestrationV2.ts#L4642-L4665))。看不懂的事件種類解成 `unknown-event`,只拿來推進游標([同檔 :4609-4640](https://github.com/pingdotgg/t3code/blob/4fec70c4/packages/contracts/src/orchestrationV2.ts#L4609-L4640))。Peer link 轉送別台的 thread 時也用同一種串流格式，「so there is no second transcript schema to maintain」([`docs/internals/05_remote.md:44-46`](https://github.com/pingdotgg/t3code/blob/4fec70c4/docs/internals/05_remote.md#L44-L46))。

**快照 + 增量 + 游標**:`subscribeThread` 的輸入是 `afterSequence`,另外可選擇接受有界快照([`orchestrationV2.ts:4527-4537`](https://github.com/pingdotgg/t3code/blob/4fec70c4/packages/contracts/src/orchestrationV2.ts#L4527-L4537))。有界快照帶 `snapshotSequence`、不透明的 `historyCursor` 和 `hasMoreHistory`,註解寫「Keep historyCursor opaque; resume events with afterSequence = snapshotSequence」([`:4556-4573`](https://github.com/pingdotgg/t3code/blob/4fec70c4/packages/contracts/src/orchestrationV2.ts#L4556-L4573))。

**斷線重連，補不到就送快照**:伺服器的判斷在 [`apps/server/src/ws.ts:1081-1132`](https://github.com/pingdotgg/t3code/blob/4fec70c4/apps/server/src/ws.ts#L1081-L1132):

- 游標比最高序號還新，或游標之後的事件已被修剪，就走 `snapshotThenLive()`(`:1103-1108`)。
- 要補的事件超過 `THREAD_RESUME_MAX_REPLAY_EVENTS`,或位元組超過上限，也改送快照(`:1127-1132`)。這個上限是 **128**([`ThreadStream.ts:18`](https://github.com/pingdotgg/t3code/blob/4fec70c4/apps/server/src/orchestration-v2/ThreadStream.ts#L18))。
- 先訂閱、再讀已存事件，重疊的部分由 client 依序號去重(`:1080`)。

**往前分頁**:HTTP `GET /api/orchestration/threads/:threadId/history?cursor=...`([`packages/contracts/src/environmentHttp.ts:758-769, 812-820`](https://github.com/pingdotgg/t3code/blob/4fec70c4/packages/contracts/src/environmentHttp.ts#L758-L820))。每頁以 10 個使用者回合、75 列、1 MiB 為界([`threadHistoryPaging.ts:16-21`](https://github.com/pingdotgg/t3code/blob/4fec70c4/apps/server/src/orchestration-v2/threadHistoryPaging.ts#L16-L21))。

**有沒有另存事件日誌**:有，SQLite 裡同時有事件與投影，但事件只是短期的續傳視窗:

- 「persisted projections are the source of truth once applied」;「The event log retains only a bounded replay window, so projections cannot be rebuilt from scratch from the log」([`01_architecture.md:32-47`](https://github.com/pingdotgg/t3code/blob/4fec70c4/docs/internals/01_architecture.md#L32-L47))。
- 保留時間 `RETAINED_EVENT_HISTORY = Duration.days(1)`([`ProjectionMaintenance.ts:55`](https://github.com/pingdotgg/t3code/blob/4fec70c4/apps/server/src/orchestration-v2/ProjectionMaintenance.ts#L55);修剪規則見 `:545-581`)。
- 搜尋用伺服器端 SQLite FTS5([`ThreadSearch.ts:75, 283`](https://github.com/pingdotgg/t3code/blob/4fec70c4/apps/server/src/orchestration-v2/ThreadSearch.ts#L75))。

**讀 agent 自己的紀錄檔嗎**:只在「匯入既有對話」時讀一次，而且是盡力而為：「Keeps the first user prompt and the most recent visible user/assistant messages (up to 200 messages total), omitting tool activity and attachments」([`docs/user/welcome-page.md:32-38`](https://github.com/pingdotgg/t3code/blob/4fec70c4/docs/user/welcome-page.md#L32-L38))。Claude 歷史則透過 Agent SDK 的 `getSessionMessages` 讀([`apps/server/src/claudeHistoryWorker.ts:1, 22-24`](https://github.com/pingdotgg/t3code/blob/4fec70c4/apps/server/src/claudeHistoryWorker.ts#L1-L24))。

**Client 離線**:client runtime 把投影和游標一起快取：「Cached projections stay readable offline, but must never imply a live connection or overwrite newer live data on reconnect」([`docs/internals/09_connection-runtime.md:35-36`](https://github.com/pingdotgg/t3code/blob/4fec70c4/docs/internals/09_connection-runtime.md#L35-L36));「Commit cached state and replay cursor together only after an update completes」(`:47-49`);實作在 [`packages/client-runtime/src/state/threads.ts:304-305, 334-335`](https://github.com/pingdotgg/t3code/blob/4fec70c4/packages/client-runtime/src/state/threads.ts#L304-L335)。手機用 expo-sqlite 存 `thread` 等快取([`apps/mobile/src/persistence/mobile-database.ts:10-20`](https://github.com/pingdotgg/t3code/blob/4fec70c4/apps/mobile/src/persistence/mobile-database.ts#L10-L20))。

**對 Purrdr 的啟示**:T3 存事件，是因為它自己發出指令、執行副作用，需要 command receipt 和 outbox(`01_architecture.md:30-43`)。Purrdr 不下指令改對話內容，只讀檔，沒有這個需求。可以借用的是**協定形狀**(快照 + 不透明游標 + 補不到就送快照 + client 快取游標)，不是儲存方式。

### 2. Codex app-server

**來源檔就是正本**:`LocalThreadStore` 「persists history through `codex-rollout` JSONL files and persists queryable metadata through the SQLite state database when available」([`codex-rs/thread-store/README.md:22-25`](https://github.com/openai/codex/blob/c8fa4de4/codex-rs/thread-store/README.md#L22-L25))。

**從來源檔投影，SQLite 只是可重建的視圖**:

- 「Stateless projection from canonical paginated rollout records to thread-history changes」;「Callers that replay a JSONL suffix should invoke it once per line, in ordinal order」([`app-server-protocol/src/protocol/thread_history_projection.rs:1-21`](https://github.com/openai/codex/blob/c8fa4de4/codex-rs/app-server-protocol/src/protocol/thread_history_projection.rs#L1-L21))。
- 投影表記住讀到哪裡：`thread_history_projection_state(next_rollout_byte_offset, next_rollout_ordinal)`([`state/thread_history_migrations/0001_thread_history.sql:34-38`](https://github.com/openai/codex/blob/c8fa4de4/codex-rs/state/thread_history_migrations/0001_thread_history.sql#L34-L38))。這就是「byte offset 游標 + 增量」,存在一份索引裡。
- 「SQLite is a rebuildable view and must never get ahead of canonical history」([`thread-store/src/local/live_writer.rs:572`](https://github.com/openai/codex/blob/c8fa4de4/codex-rs/thread-store/src/local/live_writer.rs#L572))。

**快照、分頁、續接**:

- `thread/read` 可帶 `includeTurns`(「include turns and their items from rollout history」),但整份讀取已不建議，改用 `thread/turns/list` 與 `thread/items/list` 分頁([`v2/thread.rs:1836-1844`](https://github.com/openai/codex/blob/c8fa4de4/codex-rs/app-server-protocol/src/protocol/v2/thread.rs#L1836-L1844))。
- 回合分頁用不透明 `cursor`、`nextCursor` 與 `backwardsCursor`,預設由新到舊([`:1973-1999`](https://github.com/openai/codex/blob/c8fa4de4/codex-rs/app-server-protocol/src/protocol/v2/thread.rs#L1973-L1999));項目分頁可用 item anchor 往前或往後(`:2007-2030`;[`app-server/README.md:965-984`](https://github.com/openai/codex/blob/c8fa4de4/codex-rs/app-server/README.md#L965-L984))。
- 即時通知與歷史回傳「the same `ThreadItem`」(README `:967-968`),通知 `ItemStartedNotification` 只帶 thread/turn id 與時間，**沒有序號**([`v2/item.rs:1434-1441`](https://github.com/openai/codex/blob/c8fa4de4/codex-rs/app-server-protocol/src/protocol/v2/item.rs#L1434-L1441))。
- `thread/resume` 從磁碟上的 rollout 載入；如果 thread 還在跑，就重新加入([`v2/thread.rs:366-380`](https://github.com/openai/codex/blob/c8fa4de4/codex-rs/app-server-protocol/src/protocol/v2/thread.rs#L366-L380))。

**對 Purrdr 的啟示**:這是和 Purrdr 最接近的情況：正本是 JSONL,伺服器解析後送已解析項目。Codex 沒有另存一份「帶序號的日誌」。它的 SQLite 是可丟棄的快取，不是使用者要管理的資料，也沒有保存期限設定。

### 3. Claude Code(Agent SDK、headless、Remote Control)

- **正本是本機 JSONL**:「Claude Code stores sessions under `~/.claude/projects/<encoded-cwd>/*.jsonl`」;SDK 提供 `listSessions()`、`getSessionMessages()` 讀已存的對話([Work with sessions](https://code.claude.com/docs/en/agent-sdk/sessions))。
- **來源會自己消失**:`cleanupPeriodDays` 預設 `30`,最小 `1`;背景清除「deletes transcripts without showing a message」([settings reference `#cleanupperioddays`](https://code.claude.com/docs/en/settings-reference#cleanupperioddays))。
- **來源會被換掉**:目錄說明列出 `<session>.orphaned-<timestamp>-<suffix>.jsonl`、`<session>.jsonl.superseded-<timestamp>`,「A previous transcript for the session that Claude Code set aside instead of overwriting or deleting it」([Claude directory「Cleaned up automatically」](https://code.claude.com/docs/en/claude-directory#cleaned-up-automatically))。所以 byte offset 游標必須能偵測「檔案被換掉」。
- **串流**:`--output-format stream-json`(搭配 `--include-partial-messages`)每行一個事件，只有即時串流，沒有續傳游標;續接對話用 `--continue`／`--resume`([headless](https://code.claude.com/docs/en/headless))。
- **Remote Control 有中繼，所以另存一份**:「While Remote Control is connected, the session transcript ... is stored on Anthropic servers. The stored transcript keeps the conversation in sync across your devices and lets the session reconnect after a network drop」([Remote Control「Connection and security」](https://code.claude.com/docs/en/remote-control#connection-and-security))。

**啟示**:Anthropic 需要另存，是因為手機和本機中間隔著它的伺服器；本機版本仍以 JSONL 為準。

### 4. Happy(手機遠端 Claude Code)

- **來源**:本機模式下用 `sessionScanner` 讀 Claude 的 JSONL,遠端模式讀 SDK 串流([`docs/session-protocol-claude.md:7-8`](https://github.com/slopus/happy/blob/d57625f3/docs/session-protocol-claude.md#L7-L8))。重啟時先把現有訊息標成已處理，之後只送沒看過的 key(依 `uuid` 去重)([`:364-375`](https://github.com/slopus/happy/blob/d57625f3/docs/session-protocol-claude.md#L364-L375))。
- **為什麼伺服器要存**:CLI 和手機沒有直連，靠中繼伺服器;payload 端對端加密，伺服器看不懂內容([`docs/protocol.md:3, 18`](https://github.com/slopus/happy/blob/d57625f3/docs/protocol.md#L3-L18))。「Anything that must be recoverable after reconnect is an `update` event with a sequence number」(`:15`)。
- **序號與分頁**:`SessionMessage` 有 `seq`,索引 `(sessionId, seq)`([`packages/happy-server/prisma/schema.prisma:148-161`](https://github.com/slopus/happy/blob/d57625f3/packages/happy-server/prisma/schema.prisma#L148-L161));舊頁還會搬到物件儲存(`SessionMessagePage`,`:172-187`)。`GET /v3/sessions/:id/messages` 支援 `after_seq`(往後)與 `before_seq`(往前)([`sources/app/api/routes/v3SessionRoutes.ts:65-120`](https://github.com/slopus/happy/blob/d57625f3/packages/happy-server/sources/app/api/routes/v3SessionRoutes.ts#L65-L120))。
- **協定刻意做小**:「does this create a durable sync primitive, or can it be encoded inside existing encrypted payloads without expanding the API surface?」([`docs/protocol.md:22`](https://github.com/slopus/happy/blob/d57625f3/docs/protocol.md#L22));session 協定總共 9 種事件，「A client implements the full protocol in a single `switch`」([`docs/session-protocol.md:28`](https://github.com/slopus/happy/blob/d57625f3/docs/session-protocol.md#L28))。

**啟示**:Happy 的序號屬於「中繼伺服器上的副本」,因為伺服器必須替離線的一方暫存。Purrdr 聊天不經後台(ADR-0019「考慮過但不採用」),這個理由不存在。

### 5. OpenHands agent server

- **事件檔就是 agent 狀態本身**:`EventLog`「Persistent event log ... Events are persisted to disk and can be accessed by index」([`openhands-sdk/openhands/sdk/conversation/event_store.py:45-56`](https://github.com/OpenHands/software-agent-sdk/blob/b9b1aa1e/openhands-sdk/openhands/sdk/conversation/event_store.py#L45-L56));檔名 `event-{idx:05d}-{event_id}.json`([`persistence_const.py:5-10`](https://github.com/OpenHands/software-agent-sdk/blob/b9b1aa1e/openhands-sdk/openhands/sdk/conversation/persistence_const.py#L5-L10))。
- **游標是正本的索引**:session socket 的 `after_seq`:「everything with seq > after_seq is sent before going live. Omit for live-only, -1 for full history」;取代舊的時間戳續傳，因為那是「compared naive local timestamps」([`openhands-agent-server/openhands/agent_server/session_socket.py:380-390`](https://github.com/OpenHands/software-agent-sdk/blob/b9b1aa1e/openhands-agent-server/openhands/agent_server/session_socket.py#L380-L390));`seq` 是「its on-disk index」(`:239`)。

**啟示**:OpenHands 的序號直接取自正本，不是另外存一份副本再編號。對 Purrdr 來說，對應的就是「來源檔裡的位置」。另外，用時間戳當游標已被他們放棄。

### 6. ACP(Agent Client Protocol;Zed agent panel 使用的協定)

- v1 `session/load`:「The Agent **MUST** replay the entire conversation to the Client in the form of `session/update` notifications」([`docs/protocol/v1/session-setup.mdx:136`](https://github.com/agentclientprotocol/agent-client-protocol/blob/c2e6d277/docs/protocol/v1/session-setup.mdx#L136));`session/resume` 則「**MUST NOT** replay」(`:258`)。
- v2 把兩者合併成 `session/resume` 加 `replayFrom`,目前唯一的值是 `{ "type": "start" }`;重播「uses the same updates as live delivery」,而且 Agent 可以只送每個實體的目前狀態([`docs/rfds/v2/session-resume-replay.mdx:11-14, 49-51, 63`](https://github.com/agentclientprotocol/agent-client-protocol/blob/c2e6d277/docs/rfds/v2/session-resume-replay.mdx#L11-L63))。從中段重播保留給之後的 RFD([`docs/rfds/session-cursors.mdx:34, 183`](https://github.com/agentclientprotocol/agent-client-protocol/blob/c2e6d277/docs/rfds/session-cursors.mdx#L34))。
- **什麼時候中介層才需要自己存**:session resume RFD 寫，如果 agent 只能 resume、不能 load,「it is now possible to implement a proxy/adapter that intercepts the agents messages and writes them to disk」([`docs/rfds/session-resume.mdx:40-44`](https://github.com/agentclientprotocol/agent-client-protocol/blob/c2e6d277/docs/rfds/session-resume.mdx#L40-L44))。

**啟示**:規格的立場是：歷史由擁有對話的一方重播，而且重播和即時用同一種更新;中介層只有在**來源給不出歷史**時才自己存。Purrdr 支援的五種 agent 都把對話寫在磁碟 JSONL(host `src/claude_transcript.rs`、`codex_transcript.rs`、`grok_transcript.rs`(ACP `session/update` 的 JSONL)、`antigravity_transcript.rs`、`pi_journal.rs` 各檔開頭說明)，來源給得出歷史。

## 通用典範

**記錄系統與衍生資料**:Kleppmann 在 *Designing Data-Intensive Applications*(O'Reilly, 2017)第三部導言區分 system of record(正本)和 derived data(可以從正本重建的資料，例如快取、索引);衍生資料遺失時可以從正本重建。在 Purrdr,正本是 agent 的對話紀錄檔，主機解析出來的訊息屬於衍生資料。把衍生資料存成另一份有保存期限、使用者可以清除的日誌，等於多了第二個正本，兩邊不一致時還得處理(ADR-0019 已經寫「以對話紀錄為準並修正」,host `event_journal.rs:404` 的 `correction` 就是在處理這件事)。

**事件溯源／append-only log 什麼時候值得**:Fowler 的 [Event Sourcing](https://martinfowler.com/eaaDev/EventSourcing.html) 把事件日誌當成狀態變化的正本，用途是重建狀態、時間旅行、稽核。前提是**你就是寫事件的人**。T3 Code(orchestrator)和 OpenHands(agent)符合這個前提;Purrdr 是觀察者，它的「事件」是從別人的檔案推導出來的，不符合。

整理成判斷條件，獨立日誌在以下情況才有價值:

| 條件 | 例子 | Purrdr 是否成立 |
|---|---|---|
| 自己就是對話的擁有者，需要 command receipt、outbox、重建狀態 | T3 Code、OpenHands | 否，Purrdr 只讀檔 |
| 兩端不直連，中繼必須替離線的一方暫存 | Happy、Claude Remote Control | 否，聊天不經後台 |
| 來源給不出歷史(只能 resume) | ACP session-resume RFD 的 proxy | 否，五種 agent 都有 JSONL |
| 來源會消失，而產品承諾比來源保存得更久 | — | **部分成立**:Claude 預設 30 天刪除，但日誌預設也是 30 天，預設下沒有多保存 |
| 來源會被就地改寫，需要穩定的跨裝置序號 | — | **可用別的方式解**:檔案身分 + byte offset,失效就送快照(T3 的模式) |
| 需要離線搜尋 | T3 的 FTS5 在伺服器 | 手機端搜尋只需要手機副本，不需要主機日誌 |

**直接讀來源 + 增量的代價**:(1) 來源被換掉或截短時游標失效，要能偵測並改送快照;(2) 每次開啟都要重新解析檔尾(Purrdr 已經這樣做:window 讀 256/512 KiB);(3) 往前分頁要從檔案往回掃，大檔可能慢。Codex 的解法是加可重建的 SQLite 投影，同時把 byte offset 記在投影裡(見上文 Codex 一節)。

## 對 Purrdr 的建議

### 核心聊天通道：一個深模組

外部介面越小越好，所有複雜度(選檔、解析、去重、修正、游標、失效偵測、metadata)都藏在主機服務裡。建議形狀(名稱只是示意):

| 操作 | 輸入 | 輸出 |
|---|---|---|
| 開啟 | 對話識別(路徑)、可選 `resume` 游標 | 若游標有效：從游標之後的變化;否則**有界快照**(最後 N 則已解析訊息 + metadata/progress 最新值 + `older` 游標 + `resume` 游標) |
| 跟隨(推送) | — | 訊息 **upsert**(以訊息 id 為 key,同 id 就覆蓋，對應 journal 的 correction)+ metadata 變化 + 新的 `resume` 游標 |
| 往前分頁 | `older` 游標 | 更早的一頁已解析訊息 + 下一個 `older` 游標 |

原則:

1. **游標不透明**。內部可以是 `{檔案身分(路徑 + 檔案 ID／建立時間), byte offset, 解析器版本}`,app 不解讀，原樣帶回即可。這等於 Codex 的 `next_rollout_byte_offset` 加上 T3 的不透明游標。
2. **游標失效就送快照**,不回錯誤。來源被換掉(Claude 的 `superseded`／`orphaned`)、被截短、解析器升級時都一樣處理。這就是 T3 `ws.ts:1103-1132` 的做法，app 只需要一條處理路徑。
3. **重播和即時用同一種訊息**(ACP v2、Codex 的「same `ThreadItem`」)。快照、跟隨、分頁回的都是同一種已解析訊息結構。
4. **跨裝置序號不需要主機另存**:同一個來源檔、同一個 byte offset,任何裝置拿到的結果都一樣。主機 ID + 檔案身分就扮演了現在「日誌 ID」的角色。
5. **手機副本**存「已解析訊息 + `resume` 游標」(T3 client runtime 的做法:兩者同時提交)，離線可讀、可在本機搜尋。不需要主機日誌。
6. 這個通道**不能關**:沒有保存期限、沒有開關，因為除了解析結果的短暫記憶體快取之外，它什麼都不存。

這樣也回答了盤點筆記的設計問題 3(已解析訊息走哪條通道)與問題 4(往前補讀):都由這個通道負責，不再依賴 journal。

### 日誌還有存在理由嗎

逐項對照日誌提供的東西:

| 日誌提供的 | 來源檔 + 不透明游標能不能給 | 結論 |
|---|---|---|
| 斷線後準確續讀 | 能:byte offset 游標，失效就送快照 | 不需要日誌 |
| 跨裝置一致的位置 | 能：同一個來源檔、同一個 offset | 不需要日誌 |
| 修正(同 id 內容變了) | 能:upsert 語意 | 不需要日誌 |
| 手機離線副本 | 副本在手機，主機不用存 | 不需要日誌 |
| 搜尋 | 手機副本可搜;主機端要搜可以直接掃來源檔 | 不需要日誌 |
| 來源被 agent 刪掉後仍保留 | 不能 | **唯一的差異**,但預設 30 天 = Claude 預設 30 天，預設下等於零;而且 journal 存的工具輸出已截成 4000 字並遮蔽(`src/journal_privacy.rs:1-9`),本來就不是完整封存 |
| 主機重啟後不必重新解析 | 可以加可重建快取(Codex 做法) | 效能問題，不是功能 |

依照使用者的原則(「日誌沒有真正需要記錄的東西，就不該有這個功能」)，結論是**刪除事件日誌**。

### 方案與代價

| 方案 | 內容 | 好處 | 代價 |
|---|---|---|---|
| **A. 刪除日誌(建議)** | 實作上面的核心通道;拿掉 `journal.read`、保存設定、首頁用量、隱私說明;ADR-0019 改為「已取代」,補一份新 ADR | 一條路徑、沒有第二個正本、主機上不再多一份對話內容(恢復 ADR-0012 的不落地界線)、沒有保存設定要解釋 | 要重做 0.56.0 已接上 journal 的 app 程式(`JournalLiveFeed`、`HTTPSJournal`);協定要用 `features` 宣告新通道，舊 app 繼續用凍結的 schema(facts §5-5);來源刪掉後就看不到 |
| B. 日誌降為可重建快取 | 介面同 A;主機內部可選擇用 SQLite／檔案快取解析結果與 offset(像 Codex),隨時可刪、沒有使用者設定 | 大檔開啟、往前分頁較快;介面不受影響 | 多一份要維持一致的資料;先量測確定有效能問題再做。快取同樣含對話內容，隱私說明仍要寫 |
| C. 保留成獨立的「封存」功能 | 核心通道同 A;另外做預設關閉的封存，明講用途是「agent 刪掉紀錄後還想留」,不參與聊天 | 滿足想永久保存的使用者;關掉不影響聊天 | 第二套程式與設定;要先確認真有人需要(目前的需求來源是續讀和離線，不是封存) |
| D. 維持現況(journal 為主、Swift 備援) | — | 不必重做 | 兩條路徑;日誌關閉就沒有已解析通道(facts §5-1);journal 不能往前讀，接手後看不到 500 則以前的訊息(facts §4);和使用者原則衝突 |

建議順序：先做 A 的核心通道(同時解決 facts §5 的 1、3、6),必要時再加 B;C 等有明確需求再開票。

## 未查證／不確定處

- **Happy 手機端是否有離線副本**:只讀了伺服器與協定文件，沒有讀 app(`packages/happy-*` 的 client)程式碼。
- **Codex rollout 是否會自動清除**:沒有找到相當於 `cleanupPeriodDays` 的設定，也沒有找到確定不清除的說明。Grok、Antigravity、Pi/OMP 對話紀錄的保存期限同樣沒有查。
- **Claude Remote Control 伺服器副本的細節**:文件說會存在 Anthropic 伺服器並用來重連，壓縮(compaction)改寫對話時會封存舊的伺服器 session([Remote Control「Limitations」](https://code.claude.com/docs/en/remote-control))。具體的序號或游標機制沒有公開文件，無法比較。
- **Zed agent panel 的實作**:只查了 ACP 規格，沒有讀 Zed 原始碼確認它怎麼快取或續接。
- **Kleppmann、Fowler 的引用**:依已出版的書與文章內容撰寫，本次沒有重新抓取原文核對字句。
- **byte offset 游標在 Windows 的檔案身分**:建議的「檔案 ID／建立時間」偵測檔案被換掉，未在 Purrdr 支援的三個平台實測;Claude 的 `superseded` 改名行為也沒有實測會不會讓同一路徑出現新檔。
- **效能**:方案 A 開大檔與往前分頁的成本沒有量測;是否需要方案 B 要看實測。
- T3 Code `ws.ts:1407` 的 `snapshot-required` 屬於 shell 訂閱(搭配 `httpSnapshotFallback`),thread 訂閱是直接改送快照;兩者行為不同，引用時已分開。
