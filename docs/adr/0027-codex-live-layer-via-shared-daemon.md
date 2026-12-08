# ADR-0027:Codex 即時層接上 TUI 的共用 daemon,不由主機啟動 Agent

日期:2026-12-06
狀態:已決定,主機服務端已實作(raychiutw/purrdr.host#206;spec #888 的 A6)。補充 ADR-0020;不改 purrdr.host#ADR-0024。

## 背景

手機看 Codex 只能等整段回覆寫進對話紀錄才出現。研究(`docs/research/purrdr-vs-paseo-t3code.md` A 節)原本建議由主機服務啟動並擁有 Agent(`codex app-server`),拿結構化串流。但 ADR-0020 已經否決「主機啟動並擁有 Agent」:那種 Agent 不在 herdr Pane 裡,電腦前看不到也不能介入,而接手使用者已在 Pane 裡跑的 session 是 Purrdr 的定位(ADR-0013)。

Codex 0.157.0 起,TUI 預設連到同一個使用者的**共用 app-server daemon**(`$CODEX_HOME/app-server-control/app-server-control.sock`,WebSocket 承載的 JSON-RPC);daemon 把同一個 thread 的事件廣播給所有加入的 client,核准與提問先答先贏(錄製見 purrdr.host 的 `fixtures/codex-0.174.0/`)。所以不必自己啟動 Agent,也能拿到 Pane 裡那個 TUI 的結構化即時事件。

## 決策

- **不做主機啟動並擁有 Agent 的模式**(任何 Agent)。手機啟動 Agent 照舊用 herdr 開 Pane。
- **Codex 的即時層 = 當 daemon 的另一個 client**:主機服務連到 TUI 所用的 daemon control socket,以 Pane 對應的 rollout 第一行 `session_meta` 的 id 當 thread id,先以 `thread/loaded/list` 確認 thread 已在 daemon 裡,才 `thread/resume`(`excludeTurns: true`)加入。
  - 主機服務**絕不自己另開 `codex app-server`**,也**不讓 daemon 載入它沒在跑的 thread**(`thread/resume` 對沒載入的 thread 會從 rollout 載入,TUI 以 `--no-daemon` 跑時就成了兩個寫入者)。送給 daemon 的只有 `initialize`、`initialized`、`thread/loaded/list`、`thread/resume`,以及(purrdr.host#211 起)手機核准／提問的回覆,與拒絕並說明時的 `turn/steer`。
  - Pane → thread:沿用既有辨識對話紀錄的方式(herdr 回報的 `agent_session` → rollout),再取 rollout 的 `session_meta` id。
- **對話紀錄仍是正本**(purrdr.host#ADR-0024 不變):即時層只送「正在生成的回覆」草稿,寫完的訊息照舊從對話紀錄以 `conversation.update` 送。即時層斷線或 daemon 重啟時 app 丟掉草稿、以對話紀錄為準,主機服務定期重試;接上時已寫到一半的回覆不送(缺開頭),等它從對話紀錄出現。所以不重複也不遺漏,也不需要事件日誌或序號續傳。
- **能力判斷,不是協定分支**:找不到 daemon、daemon 版本低於 0.157.0、thread 不在 daemon 裡(`--no-daemon` 或 TUI 已結束)時,該對話退回只讀對話紀錄,並回報原因讓 app 顯示提示(例如「更新 Codex 可取得即時回覆」)。協定以 `welcome.features` 的 `codex_live`、`conversation.open` 的 `live` 與 `conversation.live` 開關,0.56.x app 不受影響。
- 草稿與對話訊息一樣先遮蔽機密才送;每則草稿帶到目前為止的全文,機密被 delta 切開也不漏片段。
- 核准與 `requestUserInput` 的轉送、手機回答與「另一端先答就撤卡」由 purrdr.host#211 接在同一條即時層上;本 ADR 只定即時層本身。
- **拒絕理由**(purrdr.host#211,使用者 2026-12-06 確認):以 `turn/steer` 送進同一輪,在對話裡**以使用者訊息出現**;理由可能送不到,`permission.answer.result.message_delivered` 為 false 表示拒絕已送出、理由沒送到。

## 與 ADR-0020、purrdr.host#ADR-0024 的關係

- **ADR-0020**(只接 herdr Pane,否決主機啟動 Agent):本 ADR 是它的延伸,不是例外。ADR-0020 當時把 Codex 列為「維持現狀,等 herdr#4649(Purrdr 以 `--no-daemon` 啟動,與共用 app-server 不相容)」;共用 daemon 讓 Purrdr 不必擁有 Agent 也能拿到結構化來源,所以本 ADR 把 Codex 的來源從「只有對話紀錄」補成「對話紀錄 + daemon 即時層」,否決主機啟動模式的理由完全沿用。
- **purrdr.host#ADR-0024**(聊天直接讀對話紀錄,刪除事件日誌):不變。即時層不保存任何東西、不帶序號,斷了就以對話紀錄重新同步;研究裡「Codex app-server 以 JSONL 為正本」的觀察在這裡同樣成立。

## 考慮過但不採用

- **主機啟動 `codex app-server` 並擁有 thread**(研究原建議,T3 Code／Paseo 的做法):Agent 不在 Pane 裡,電腦前看不到也不能介入;且主機另開 app-server 會和 TUI 搶同一個 thread 的寫入。
- **對沒載入的 thread 直接 `thread/resume`**:會讓 daemon 從 rollout 載入,與 `--no-daemon` 的 TUI 成為兩個寫入者。
- **讀 TUI 畫面判斷正在寫的文字**:不可靠(ADR-0020 的背景)。
- **以 delta 原樣轉送**:機密樣式可能被切在兩個 delta 之間,遮蔽不到。

## Consequences

- **Purrdr 自己開的 Codex Pane 目前拿不到即時層**:主機服務的 `agent.start` 與 Codex 啟動器照 herdr 建議固定帶 `--no-daemon`(purrdr.host `structure_operations.rs`),那些 TUI 不在 daemon 裡,即時層會回報 `thread_not_in_daemon`。要讓它們也有即時層,得另開票重新評估 `--no-daemon`(herdr#4649 與 Pane 身分)。使用者自己在 Pane 裡以預設方式跑的 Codex 才有即時層。
- ~~App 要處理 `conversation.live` 的草稿(以 item id 取代、`turn_completed` 或 `unavailable` 時丟掉)與不支援時的提示(purrdr.ios#905)。~~ **更新(2026-12-07)**:purrdr.ios#905 已 wontfix,**app 端不做 `conversation.live` 的草稿處理**,全 repo 沒有消費者;草稿的合併規則(以 item id 取代、`turn_completed` 或 `unavailable` 時丟掉)只是主機服務端與協定的約定。
- 尚未以真 Codex TUI 對照:TUI 實際送的 `initialize` 與 `thread/resume` 參數、TUI 跑一輪時第三個 client 收到的事件,都只以腳本 client 的錄製驗證(purrdr.host 的 fixture 說明);上線前要用真 TUI 驗一次。
- Windows 目前不接即時層(回報 `unsupported_platform`)。
