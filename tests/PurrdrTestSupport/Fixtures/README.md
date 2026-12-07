# 錄製回應(假主機回放用)

假主機(`FakeHost`)回放的主機回應，一律從**真實主機**錄下，不照程式碼手寫。目錄依 herdr 版本分(`herdr-0.9.5/`)。

## 錄製

```bash
scripts/record-herdr-fixture.sh <檔名> <method> [params JSON] [ssh 目的地]
```

腳本經 `herdr remote-api-bridge` 送一行請求(stdin 保持開著 2 秒，不送 EOF),只留第一行回應，並自動把家目錄換成 `/Users/demo`、使用者名稱換成 `demo`、session UUID 換成 `00000000-…-000000000001` 這類假值。

**workspace 名稱、終端機標題、資料夾名稱腳本不會動**:存檔後一定要打開檢查，換成假值，再用 `grep` 確認沒有真實的專案名稱或路徑。

## 清單

| 檔案 | 請求 | 錄製日期 | 用來驗證 |
|---|---|---|---|
| `herdr-0.9.5/session.snapshot.ndjson` | `session.snapshot {}`(作者的 Mac,3 個 Claude Code agent + 1 個 shell pane) | 2026-11-15 | snapshot 解碼、Agent 列表分組 |
| `herdr-0.9.5/error.invalid-request.ndjson` | 格式錯誤的請求(`params` 不是合法 JSON) | 2026-11-15 | herdr 錯誤 envelope 保留錯誤碼與原文 |
| `herdr-0.9.5/ping.ndjson` | `ping {}`(作者的 Mac) | 2026-11-15 | 連線測試讀伺服器版本 |
| `herdr-0.9.5/integration.list.ndjson` | `integration.list {}`(作者的 Mac) | 2026-11-15 | 連線測試列出主機上有的 agent 整合 |
| `herdr-0.9.5/session-control/*.stdout.ndjson`、`*.stdin.ndjson` | `herdr terminal session control`／`observe` 的 stdout 原樣與我方送出的 stdin(#4 spike,40×12 乾淨 bash) | 2026-11-15 | Pane 終端機的 frame 解析、`terminal.closed` 分類、輸入格式;情境說明與重錄方式見 `docs/research/terminal-session-control-macos.md`「Fixture」 |
| `herdr-0.9.5/windows/*` | Windows 主機(#6 spike,server 0.9.5,登入 shell 是 Git Bash):bridge 的 `ping`(`ping.ndjson` 是 Git Bash 直接呼叫,`ping.powershell.ndjson` 是 PowerShell `-EncodedCommand` 包裝，兩者 bytes 相同)、JSON 無效的錯誤、`events.subscribe` 的 ack + `workspace_closed` 事件、連不到 socket 的 stderr(`error.server-not-running.stderr.txt`);`session-control/` 是自建 PowerShell pane 的 control／observe stdout(40×12)。#26 加錄：Git Bash 的 `uname -s`(`uname.mingw.stdout.txt`)、預設 shell 是 PowerShell 時同一行 `uname` 的 stderr(`uname.powershell.stderr.txt`,CLIXML、系統語系 Big5,在 Git Bash 裡以 `powershell.exe -EncodedCommand` 模擬)、對話紀錄 PowerShell 腳本對暫存資料夾裡三行測試檔的輸出(`transcript.window`／`transcript.tail.stdout.txt`) | 2026-11-16 | Windows 的回應走同一條解析路徑(`WindowsHostRecordingTests`)。帳號、主機名換成 `demo`/`DEMO-PC`,terminal id 換成 `term_0000000000d00N`;情境與重錄方式見 `docs/research/terminal-session-control-windows.md`「Fixture」 |
| `herdr-0.9.5/events.subscribe.started.ndjson` | `events.subscribe`(3 個 agent pane 的 `pane.agent_status_changed` + 全主機事件),只留 ack | 2026-11-15 | 訂閱開始(`subscription_started`) |
| `herdr-0.9.5/event.pane-agent-status-changed.ndjson` | 真實主機 `events.subscribe` 收到的狀態事件(#159 唯讀錄製，錄製只留事件名與欄位名);pane／workspace id 與狀態換成假值 | 2026-11-18 | 狀態事件名是 `pane.agent_status_changed`(點)、`data` 沒有 `type`;其他事件名用底線(`pane_focused`、`workspace_closed`) |
| `herdr-0.9.5/error.pane-not-found.ndjson` | `events.subscribe` 訂閱不存在的 pane `w9:pZ` | 2026-11-15 | 訂閱被拒;也當作 `events_lost` 的底(見下) |
| `herdr-0.9.5/error.unknown-subscription-type.ndjson` | `events.subscribe` 訂閱 herdr 不認得的型別 `pane.turn_completed` | 2026-11-15 | 未知型別讓整個訂閱被拒(保留備查) |
| `herdr-0.9.5/agent.wait.matched.ndjson` | `agent.wait {target, until:[idle,done], timeout_ms:300}`,對一個已閒置的 agent(唯讀：只等待，不送任何輸入) | 2026-11-16 | 等待符合(`agent_info`);也當 `agent.prompt` 成功回應的底(見下) |
| `herdr-0.9.5/error.agent-wait-timeout.ndjson` | `agent.wait {target, until:[working,blocked], timeout_ms:300}`(唯讀) | 2026-11-16 | herdr 自己的 `timeout`(停滯);也當其他 `agent.prompt` 錯誤的底 |
| `herdr-0.9.5/workspace.get.ndjson` | `workspace.get {"workspace_id":"w1"}`(唯讀;label 換成假值) | 2026-11-16 | `workspace_info` 形狀，當作 `workspace.rename` 成功回應的底 |
| `herdr-0.9.5/error.workspace-not-found.ndjson` | `workspace.get {"workspace_id":"w99"}` | 2026-11-16 | `workspace_not_found`;也當作其他 workspace 錯誤的 envelope 底 |
| `herdr-0.9.5/error.not-git-worktree.ndjson` | `worktree.list {"cwd":"/tmp"}`(唯讀) | 2026-11-16 | 建 worktree 時資料夾不在 git repo(`not_git_worktree`) |
| `herdr-0.9.5/pane.report-metadata.ndjson` | `pane.report_metadata`(`phone:on`、`model`、`ttl_ms` 45000、`seq`) | 2026-11-16 | 在場回報被接受(`{"type":"ok"}`) |
| `herdr-0.9.5/pane.read.visible.ndjson` | `pane.read {pane_id, source:"visible", lines:40}`,對一個**已經閒置**的 Claude pane(唯讀) | 2026-11-16 | `pane_read` envelope 的形狀。**`text` 整段換成手寫的 `screens/claude-idle.txt`**、pane／tab id 換成假值(原畫面含個人內容) |
| `herdr-0.9.5/pane.read.agents-pane.ndjson` | `pane.read {"pane_id":…,"source":"visible","lines":40}`(一個有 5 個背景 agent 在跑的 Claude Code pane) | 2026-11-16 | 背景 agents 窗格的解析與讀取時機(#17)。窗格的記號、種類、經過時間、tokens、`↓ 4 more` 與欄寬原樣;回覆內容、輸入框、狀態列(專案、分支、費用)與每列的任務文字換成假值 |
| `herdr-0.9.5/pane.read.ansi.*.ndjson` | `pane.read {pane_id, source:"visible", lines:40, format:"ansi"}`,對自建 `purrdr-test` workspace 裡的 Claude Code 2.1.326(`CLAUDE_CODE_ENABLE_PROMPT_SUGGESTION=true claude --model haiku`,資料夾是有兩個 commit 的暫存 git repo) | 2026-11-17 | 建議提示詞辨識(#122,見下) |

### 建議提示詞的畫面(`pane.read.ansi.*`,#122)

錄製方式:`herdr workspace create --label purrdr-test --no-focus --cwd <暫存 git repo>`,只對建立時拿到的 pane 操作(`pane run`、`send-text`、`send-keys`),
以 `herdr remote-api-bridge` 送上面的請求存檔;最後 `/exit`、`herdr workspace close <id>`,以 `herdr workspace list` 確認已不存在。沒碰其他 workspace／pane。
帳號接近每週用量上限(會暫停建議),所以 session 以 `CLAUDE_CODE_ENABLE_PROMPT_SUGGESTION=true` 啟動。pane 寬 160 欄，行尾是 `\r\n`,ANSI 序列原樣。

| 檔案 | 情境 |
|---|---|
| `session-start` | 信任資料夾後剛開的 session:輸入列 `❯`+NBSP + `ESC[2m` 的 `Try "create a util logging.py that…"`(引號內截斷) |
| `session-start-short` | 重開一個 session:`Try "refactor <filepath>"` |
| `suggestion` | 第二輪回完後的建議:`❯`+NBSP + `ESC[0mESC[2madd subtract to calc.py ESC[0m`(第一輪沒有建議) |
| `typed` | 同一畫面在輸入列打了 `hello there`(沒有任何 SGR;刪掉後建議又出現) |
| `no-suggestion` | 切到 plan mode 再問一輪:輸入列只有 `❯`+NBSP(plan mode 不產生建議) |

**換成假值**:工作資料夾 → `/Users/demo/Projects/ledger`、方案名稱 → `Claude Pro`、用量提醒的時區 → `UTC`、要求管理員加額度的句子改成一般說法;
pane／tab／workspace id → `w1:pA`／`w1:tA`／`w1`。對話內容是錄製時自己打的範例。存檔前以腳本確認沒有真實的使用者名稱、路徑或組織。
`<signal … />` 裸標籤(2.1.326 已修正)錄不到，測試以 `suggestion` 為底換掉建議文字。

## Claude Code 對話紀錄(`claude-code/`)

`claude-code/session.jsonl`:從作者 Mac 上真實的 Claude Code 2.1.317–2.1.323 對話紀錄(`~/.claude/projects/…/*.jsonl`)擷取 30 行，2026-11-16。只讀取來源，不改動。

- **保留原樣**:每行的 `type`、欄位與旗標(`isMeta`、`promptId`、`origin`、`sourceToolUseID`、`isSidechain`、`is_error`…)、content block 的種類與順序、model、usage、時間戳。涵蓋：本地指令(`/effort` 的 caveat、command-name、local-command-stdout)、`api-request-blob`、使用者打的字、空的與有內容的 thinking、Bash／Edit／Skill 工具呼叫與結果(含失敗)、`Skill` 載入時的 meta 行、`queued_command` attachment、slash 指令載入 skill 的 meta 行、表格與程式碼的回覆、`system` 行。
- **換成假值**:所有文字內容、工具輸入與結果、路徑(`/Users/demo/Projects/ledger`)、session id、uuid(`00000000-0000-4000-8000-…`)、簽章;拿掉 `wireToolInputs`、`requestRef` 等可能帶原文的欄位。一個 Bash 呼叫改名為 Edit(輸入一起換)。
- 存檔後以 `grep` 確認沒有真實的使用者名稱、專案名稱或主機名。

`claude-code/delegation.jsonl` 與 `claude-code/subagents/`(#17):從作者 Mac 上兩份真實對話紀錄(Claude Code 2.1.317 與 2.1.325)與其 session 資料夾的 `subagents/` 擷取，2026-11-16。只讀取來源，不改動。

- `delegation.jsonl` 8 行：背景 `Agent` 呼叫、它的「Async agent launched」結果、harness 寫的任務通知、前景 `Agent` 呼叫與 hand-back 結果(含 `<usage>`)、`SendMessage` 呼叫與 `resumedAgentId` 結果、`queued_command` 的任務通知(只有 task-id)。
- `subagents/`:背景與前景 agent 的 `agent-<id>.meta.json`,以及背景 agent 對話紀錄的前 6 行(sidechain 的 user／assistant／tool_result,加一個 attachment)。
- **保留原樣**:行的結構、旗標(`origin.kind`、`promptSource`、`isSidechain`…)、harness 固定說明句、`<task-notification>` 的標籤與 `<usage>` 數字、hand-back 框的格式與兩格縮排、meta 的欄位、model、usage、時間戳。
- **換成假值**:所有文字內容(description、prompt、報告、結果、summary)、工具輸入與結果、路徑(`/Users/demo/Projects/ledger`、`/private/tmp/demo/tasks/…`)、session id、uuid(`00000000-0000-4000-9000-…`)、tool use id(`toolu_demo_d0N`)、agent id(`ad3e…`);拿掉 `wireToolInputs`、`requestRef`、`pin`、`outputFile`、`<worktree>` 等可能帶原文的欄位。
- **兩份來源合在一起**:第 5–7 行(`SendMessage`、續跑結果、排隊中的通知)取自另一份對話紀錄，收件的 agent id 換成第 0–2 行背景 agent 的 id,好組成「完成 → 續跑 → 再回報」的序列;因此第 7 行的時間戳早於第 5、6 行(判斷依檔案順序，不看時間戳)。
- 擷取腳本的做法：以 Python 讀 JSON、依欄位名換值，再 `grep` 確認沒有真實的使用者名稱、專案名稱、主機名或原始 id。

`claude-code/shell.jsonl`(#43):從作者 Mac 上真實的 Claude Code 2.1.317–2.1.322 對話紀錄擷取六組 `!` 指令(`<bash-input>` 行 + 下一行 `<bash-stdout>`/`<bash-stderr>`),2026-11-16。只讀取來源，不改動。

- 六組涵蓋：一行輸出(行首空白)、67 行 stdout + stderr、HTML 跳脫的 `-&gt;`、`(Bash completed with no output)`、只有 stderr、含 ANSI 色碼的輸出。每組之後接一行 `file-history-snapshot`(真實紀錄也是這樣交錯)。
- **保留原樣**:行的欄位與旗標(`promptId`、`turnOrigin`、`turnPosition`、`userType`、`entrypoint`、`version`)、指令與輸出的前導空白與換行位置、`<bash-stderr>` 開頭的換行、ANSI 序列、跳脫字、空的 stderr 標籤;同一組內兩行的時間差。
- **換成假值**:指令與輸出中的路徑、專案與資料名稱、網址、雜湊、資料庫 id、金鑰名稱;uuid(`00000000-0000-4000-8000-0000000001…`)、session id、cwd、gitBranch;時間戳平移到 2026-11-14,各組間隔 5 分鐘。拿掉 `slug` 等其他欄位。
- **最後一行(執行中)是手寫的**:以第一組的輸入行為底，只換指令與時間;真實紀錄中執行中的指令就是檔尾的 `<bash-input>` 行。
- 中斷、`&amp;`、`<persisted-output>`、超長輸出錄不到，測試以其中一行為底改動(見 `ShellExchangeTests`)。
- 擷取腳本的做法：以 Python 讀 JSON、只留上列欄位、依字串表換值，再 `grep` 確認沒有真實的使用者名稱、專案名稱、主機名或原始 id。

`claude-code/workflow/`(#17):**不是錄製的**。作者 Mac 上所有 `~/.claude/projects` 都沒有 `Workflow` 工具的紀錄、run 檔或 journal,所以 `run.json` 與 `journal.jsonl` 依行為規格 §4.6 描述的欄位寫成(journal 最後一行刻意撕裂)。測試裡 `Workflow` 呼叫與「Workflow launched」結果也是以 `delegation.jsonl` 的行為底改成。之後錄得到真實 workflow 時應換掉。

`claude-code/agent-files.jsonl`(#223):Agent 寫檔、改檔、讀圖片、工具結果帶圖的對話紀錄,**Claude Code 2.1.328**(model `claude-haiku-5-5`),2026-11-19,Windows 11 主機(作者的 PC)。
**不讀使用者既有的對話紀錄**:在自建的空暫存資料夾以非互動模式 `claude -p "<步驟>" --session-id <新 uuid> --model haiku --strict-mcp-config --mcp-config <自寫的 MCP>
--allowedTools "Write,Edit,Read,mcp__shot__take_screenshot" --permission-mode acceptEdits` 跑一輪，再以 `--resume` 跑第二輪;資料夾裡只有自己產生的
`orange.png`(16×16)、`teal.jpg`(16×16)、`wide.png`(3000×2000)。截圖工具是自寫的 stdio MCP(`shot`,`take_screenshot` 回一段文字 + 8×8 PNG),
不碰瀏覽器或真實畫面。擷取後刪掉暫存資料夾、該 session 的 jsonl、`<session>/tool-results/` 與 `~/.claude/session-env/<session>`。

| 行 | 情境 |
|---|---|
| 1、13 | 兩輪的使用者 prompt(錄製時自己寫的步驟) |
| 2–3 | `Write` 新建 → `toolUseResult.type: "create"` |
| 4–5 | `Edit` → `toolUseResult` 沒有 `type`,有 `oldString`／`newString`／`originalFile`／`structuredPatch`／`replaceAll` |
| 6–7 | `Read` PNG → `tool_result` 內 `image` 區塊 + `toolUseResult.type: "image"` |
| 8–9 | `Read` JPEG(`image/jpeg`) |
| 10–11 | MCP 工具結果帶圖：`toolUseResult` 是**陣列**(text、image、`[Image: source: <路徑>]` text);CLI 另把圖存到 session 的 `tool-results/` |
| 12、19 | 兩輪最後的文字回覆 |
| 14–15 | `Write` 覆寫既有檔 → `type: "update"`、`originalFile`、`structuredPatch` |
| 16–18 | `Read` 大圖(3000×2000 縮成 2000×1333):`dimensions` 原始與顯示尺寸不同，另接一行 `isMeta` 的 `[Image: original …, displayed at …]` |

- **保留原樣**:行的欄位、旗標(`promptId`、`sourceToolAssistantUUID`、`permissionDecision`、`mcpCallNotReadOnly`、`isMeta`、`turnCompanion`、`caller`、`attributionMcpServer`…)、
  `toolUseResult` 的結構與數值(`originalSize`、`dimensions`、`structuredPatch` 含 `\ No newline at end of file`)、Windows 路徑的反斜線、檔案內容(錄製用的無意義樣本)、model、usage、時間戳。
  16×16／8×8 圖的 base64 原樣(本來就是自己產生的小圖)。
- **換成假值**:暫存資料夾 → `C:\Users\demo\Projects\ledger`;家目錄 → `C:\Users\demo`;`~/.claude/projects/` 下的資料夾名 → `C--Users-demo-Projects-ledger`;
  session id → `00000000-0000-4000-a000-000000000223`;uuid → `00000000-0000-4000-a000-0000000000NN`;promptId → `…-b000-…`;tool use／message／request id → `toolu_demo_fNN`／`msg_demo_fNN`／`req_demo_fNN`。
  `wide.png` 的 base64(17 KB)換成 16×16 小圖，`dimensions`／`originalSize` 保留原值。拿掉 `wireToolInputs`、`requestRef`。
- **只留相關行**:拿掉 thinking 行(簽章)、`ToolSearch`(載入 MCP 工具)、attachment、`api-request*`、`session-owner`(帳號 id)、`queue-operation`、`last-prompt` 等;
  `parentUuid` 改成指向前一個保留行(第 1 行為 `null`),所以鏈結是連續的，不是原檔的鏈結。
- 擷取腳本的做法：以 Python 讀 JSON、依欄位名換 id、對所有字串做路徑替換，再 `grep` 確認沒有真實的使用者名稱、帳號／組織 id、暫存路徑或原始 id。
- **錄不到**:Codex 圖片生成(`saved_path`)——這台與作者的 Mac 都沒有安裝 Codex CLI;macOS／Linux 路徑形式(錄製主機是 Windows);`NotebookEdit`、`MultiEdit`、
  `Read` PDF、`SendUserFile`(只在 Remote Control／雲端 session 可用)。

## 錄不到、以真實回應為底改動的情境

測試以 `FakeReply.recorded(_:modify:)`／`Fixtures.modifiedLine` 改動真實回應，改了什麼寫在測試裡:

- **`input_pending`**:herdr 0.9.5 的 schema(`herdr api schema --json`)與執行檔都沒有這個欄位，主機永遠不會送;行為規格 F2.2 要求出現時要讀，測試在錄製的 snapshot 上加上它。
- **`events_lost`**:要讓伺服器的事件歷史溢出才會發生。錯誤碼與訊息取自 herdr 0.9.5 執行檔的字串,envelope 形狀沿用 `error.pane-not-found.ndjson`。
- **事件行**:狀態事件以 `event.pane-agent-status-changed.ndjson` 為底(#159 實測);其他事件(`workspace_updated` 等)名稱用底線，依 schema 的 EventEnvelope 寫在測試裡。事件只當重讀的觸發，內容不影響結果。
- **`agent.prompt`／`pane.send_keys`**:錄製會把文字或按鍵送進真的 agent,**一律不錄**。`PromptReplies` 以上面兩份唯讀的 `agent.wait` 錄製為底改動：成功換成 `agent_prompted`(`herdr api schema --json`),錯誤碼換成 `agent_prompt_stalled`(訊息取自執行檔字串)、`agent_blocked`、`agent_input_pending`;`delivery: "written_to_pty"` 只有 fork 會送，用來測「無法驗證」的 fallback Enter。按鍵成功的 `{"type":"ok"}` 沿用 `pane.report-metadata.ndjson`。
- 其他狀態組合(blocked、改名、移除 pane、workspace 順序)用 `SnapshotEdit` 改錄製的 snapshot。
- **會改主機狀態的 workspace 操作**(`workspace.rename`、`workspace.close`、`worktree.create`)**不在作者主機上執行**。成功回應：rename 以 `workspace.get.ndjson` 為底改 label;close 的 `{"type":"ok"}` 與 worktree 的 `worktree_created` 依 `herdr api schema --json` 寫在測試裡。`workspace_group_close_required` 碼取自 herdr CLI 文件(cli-reference「Worktrees」),envelope 沿用 `error.workspace-not-found.ndjson`。
- **切分、zoomed、只出現在版面的 tab／pane**:錄製時主機上每個 tab 都只有一個 pane,以 `layouts[]` 改動模擬(見 `SpacesLayoutTests`)。

## 「需要你」的畫面(`screens/`)——依行為規格手寫、未實測

`screens/*.txt` 是 pane 的 visible 畫面(`pane.read` 的 `text`),給提示解析與作答測試用(#14)。**不是錄製的**:
作者主機上沒有正在問問題的 agent,而為了錄製去製造 blocked 狀態會把按鍵送進真的 agent,所以一律不錄。
形狀依 `docs/research/herdrchat-behavior-spec.md` §5.2–§5.4 的描述(Claude 2.1.286／2.1.299 的權限與信任提示、
AskUserQuestion 的分頁頭與多選、Codex 的 `›` 游標與 `Would you like to…` 段落、Grok 的 `(●)` 列、agy 的折行資料夾),
內容(指令、路徑、問題)是自己寫的範例。測試用 `PaneScreens.read(_:)` 把它放進錄製的 `pane.read` envelope。
真機第一次看到 blocked 畫面時，以唯讀的 `pane.read` 讀下來去識別化，換掉對應的檔案。

- **`claude-ask-single.txt`:真實畫面結構**(2026-11-27,**Claude Code 2.1.332**、herdr 0.9.5,作者的 Mac,使用者同意)。在作者自己的 Claude Code pane 跳一題單選 AskUserQuestion,
  以唯讀 `herdr pane read <pane> --source visible --lines 60` 讀下。保留結構(單題標題列 `☐ <header>`、題目前的左邊線 `│ `、
  164 欄分隔線、分隔線下的 `5. Chat about this`、`↑/↓ to navigate` 提示),對話、題目與選項換成自己寫的範例。

`screens/*-panel-*.txt` 是 slash 指令開出的面板(#45)。

- **`claude-panel-model.txt`、`claude-panel-effort.txt`:真實錄製**(#65,2026-11-16,**Claude Code 2.1.325**、herdr 0.9.5,作者的 Mac,使用者同意)。
  錄製方式：以 `herdr workspace create --no-focus --label purrdr-fixture --cwd <空的暫存資料夾>` 建一個專用 workspace,
  只對它的 pane(建立時拿到的 id)操作：`herdr pane run <pane> claude`,信任該空資料夾後，送 `/model`(`send-text` + `send-keys enter`)、
  `herdr pane read <pane> --source visible --lines 40` 存檔、`send-keys esc` 關閉(畫面回「Kept model as …」);`/effort` 同樣做法(回「Cancelled」)。
  不送 prompt、不選任何選項、不改設定;最後 `/exit`、`herdr workspace close <id>`,以 `herdr workspace list` 確認已不存在。沒碰其他 workspace／pane。
  pane 寬 160 欄、32 列，畫面原樣保留(行首空白、`▔` 分隔中間夾的文字、對齊)。
  **換成假值**:工作資料夾 → `/Users/demo/Projects/ledger`、方案名稱 → `Claude Pro`、用量提醒的時區 → `UTC`、要求管理員加額度的句子改成一般說法。
  存檔後以 `grep` 確認沒有真實的使用者名稱、主機名、路徑或組織。
- **`claude-panel-confirm.txt`(「Switch model?」確認)、`codex-panel-model.txt`:仍依行為規格 §5.6 手寫**。
  確認畫面要在模型面板選定才出現(會改設定),作者的 Mac 沒有 Codex,所以不錄。
- 真實畫面和 #45 手寫版的差異(解析器已跟著改):`▔` 分隔中間會夾文字(用量提醒、`◐ medium · /effort`);
  `/model` 有 5 個模型加一列沒有編號的 `▸   More models`(目前不當選項)、調整列是 `◐ Medium effort (default) ←/→ to adjust`;
  `/effort` 的軌道上方有 `Faster … Smarter`、軌道右邊有 `Ultracode  off`／`Tab to toggle`(目前不提供)、軌道下方有一行說明、
  提示行多了 `s for this session only`。

## Antigravity CLI 真實錄製(`screens/agy-*.txt`、`other-agents/antigravity/live-1.5.14/`,#445)

**真實錄製**(2026-11-23,**Antigravity CLI 1.5.14**、herdr 0.9.5、作者的 Mac,使用者同意;Gemini 4 Neon,方案 Google AI Pro)。

- **錄製方式**:`herdr workspace create --no-focus --label purrdr-fixture --cwd <暫存資料夾>` 建專用 workspace,只對它的 pane 操作;
  `herdr agent start fixture --kind agy --pane <pane> -- --settings <暫存 settings.json>`。暫存設定只開 statusline(`stack_with_default: true`,
  指令把 stdin 的 JSON 存檔),**沒改使用者的全域設定**。畫面以 `herdr pane read <pane> --source visible --lines 40` 存檔(pane 寬 163 欄，原樣保留)。
  權限提示由 prompt 觸發(建立 `note.txt`、執行 `date -u`、修改 `sample.txt`、以 `ask_question` 問一題);回答只送單一數字鍵。
  最後 `/exit`、`herdr workspace close <id>`。沒碰其他 workspace／pane。
- **換成假值**:email → `demo@example.com`、工作資料夾 → `/Users/demo/Projects/fixture-work`、家目錄 → `/Users/demo`、對話 id → `00000000-0000-4000-8000-000000000000`、
  log 檔名的時間。存檔後以 `grep` 確認沒有真實 email、使用者名稱、路徑或 id。
- **畫面**:信任提示(`agy-cli-trust`,文字與手寫的 `agy-trust.txt` 不同:多了 `Do you trust the contents of this project?`、`Antigravity CLI requires …`)、
  四種權限模式的閒置畫面(`agy-idle-{auto,plan,default,accept-edits}`)、`/help` 三個分頁(`commands` 共 51 項，分三段)、`/model`(含 effort 滑桿;
  `-moved` 是移到 Gemini 4 Argon 並往右調 effort 的樣子)、`/effort`、建立／執行指令／修改檔案的權限提示與回答後畫面、`ask_question` 提問、工作中(`Working...`)。
- **`live-1.5.14/`**:這次對話的 `transcript.jsonl`、herdr 對兩種提示的 `agent explain` 結果、statusline JSON(每種「模式 × agent_state」一份)。

### 實測發現(影響 #446–#448)

- **權限模式**:`Shift+Tab` 循環順序是 auto → plan → default → accept-edits → auto。狀態列右下是「模式 · 模型 · effort」,
  **default 模式不顯示模式那一段**(只有「模型 · effort」),statusline JSON 也**沒有 `cycle_mode`**;輸入框上方提示行依模式不同
  (`Auto mode: edits & safe commands auto-approved (shift+tab to cycle)` 等，default 沒有)。
- **回答**:權限提示與 `ask_question` 都是**單按數字即生效**(不需 Enter)。指令權限有四個選項(執行一次、這段對話永遠允許同前綴、永久允許並寫入 settings.json、取消),
  建立與修改檔案各兩個選項;`ask_question` 自動加 `Write-in...`。
- **herdr 的「需要你」**:herdr 0.9.5(agy 偵測規則 2026.10.05.1)**認不出 agy 1.5.14 的權限提示**(`rule: none`,退回 idle、回報 `done`);
  `ask_question` 則正確認成 `blocked`(`rule: question_prompt`)。
- **`/model`、`/effort`**:`/model` 面板內含 effort 滑桿;不同模型的 effort 等級不同(Gemini 4 Neon 到 xhigh,Gemini 4 Argon 只到 high)。Esc 取消時畫面沒有提示，
  對話紀錄區留下 `⎿  Exited /model command`。
- **statusline JSON**:`quota` 除了文件寫的 `gemini-5h`、`gemini-weekly`、`3p-5h`、`3p-weekly`,還有**未記載的 `gemini-argon-wtu-weekly`**(程式要容忍未知 bucket);
  有 `version`、`plan_tier`、`context_window`(`context_window_size` 1048576)。**`transcript_path` 是錯的**(指向 `~/.gemini/antigravity/brain/…`,
  實際檔案在 `~/.gemini/antigravity-cli/brain/…`),不要依賴它。

### Antigravity 會送按鍵的功能:驗證現況(#447)

- **已用錄製驗證、開放**:回答權限提示與 `ask_question`(單按數字,#445)、**切換權限模式**(Shift+Tab 輪替 auto → plan → default → accept-edits,
  切換後的狀態列以 `agy-idle-*` 四張畫面對照;只在閒置時切換,錄製沒有工作中按 Shift+Tab 的畫面)。
- **維持未驗證、不開放**:在 app 內選模型與調 effort(`/model`、`/effort` 面板)。面板畫面已錄(`agy-panel-*`),但沒錄到**選定之後**的結果,
  所以不知道 Enter 是只改這個 session、還是寫進使用者設定,也不知道 Esc 的後果。要開放需要在專用 workspace 補錄:
  1. `/model` 移到另一個模型後按 Enter:畫面、狀態列、對話紀錄(`<USER_SETTINGS_CHANGE>`)、`~/.gemini/antigravity-cli` 設定檔有沒有被改;
  2. `/model` 面板內 `←/→` 調 effort 後 Enter 的結果,以及不同模型 effort 等級數量不同時游標落點;
  3. `/effort` 單獨面板調整後 Enter、Esc 各自的畫面;
  4. Agent 工作中按 Shift+Tab 的結果(目前 app 在工作中鎖住切換);
  5. 權限提示開著時按 Shift+Tab 的結果(herdr 認不出 agy 權限提示,app 看不到 blocked)。

## Tailscale SSH check mode(`tailscale/`)——依文件模擬、未實測

`tailscale/check-mode.banner.txt`:Tailscale SSH 在 check mode 時送出的 SSH 認證橫幅。**不是錄製的**:作者的 Mac 無法經 Tailscale SSH 連自己，也不變更作者的 ACL。
內容依 Tailscale 原始碼(`ssh/tailssh/tailssh.go` 以 `SendAuthBanner` 送出控制端的訊息)與使用者回報的實際文字寫成，網址是假值。來源與未驗證事項見 `docs/research/tailscale-ssh-check-mode.md`。拿到真機的橫幅後應換掉。

## 其他 agent 的對話紀錄(`other-agents/`)——依文件撰寫、未實測

作者的 Mac 上沒有 Grok、Antigravity、Pi、OMP、Codex,這些檔案**不是**從真實主機擷取，而是依下列來源**手寫**的(#25)。
格式是各 agent 的內部檔案，可能與實際版本不同;拿到真實 session 後應換成擷取檔。內容(專案、路徑、文字)都是自己寫的範例。

| 檔案 | 格式依據 | 涵蓋 |
|---|---|---|
| `other-agents/grok/updates.jsonl` | 行為規格 §4.3(依 Grok 1.0.52 描述)、ACP `session/update` 通知的形狀 | 使用者訊息、Grok 自己寫的 prompt(`syntheticPrompt`)、thought、`tool_call`(`x.ai/tool` 名稱)、進度更新、completed／failed 結果、diff 結果、`_x.ai/session/update` 的 plan(忽略)、沒有 `eventId` 的行 |
| `other-agents/antigravity/transcript.jsonl` | 行為規格 §4.4(依 agy 1.3.6 描述)。`tool_calls[i]` 的參數欄位名沒有公開文件，這裡用 `args` | `USER_EXPLICIT` 與 `USER_REQUEST`、模型切換的 `USER_INPUT`、`PLANNER_RESPONSE`(thinking、文字、呼叫、token)、`GENERIC` 輸出(Created At／Completed At、CRLF)、`EPHEMERAL_MESSAGE`(忽略) |
| `other-agents/pi/session.jsonl` | 行為規格 §4.5;Pi 官方文件 `packages/coding-agent/docs/session-format.md`、`message-types.md`(github.com/badlogic/pi-mono,2026-11-16 取用) | session header、`model_change`、`thinking_level_change`、system 訊息(忽略)、user(字串與 block、圖片)、assistant(thinking、redacted、`redactedThinking`、toolCall、usage、stopReason)、toolResult(含錯誤)、`compaction`、`branch_summary`、`reset_boundary`、中斷的輪次(usage 為 0) |
| `other-agents/codex/rollout.jsonl`(#24) | 行為規格 §4.2(依 Codex 0.157–0.163 的描述);openai/codex 公開原始碼的 rollout 形狀(`{timestamp, type, payload}`)與 `-c` 解析(2026-11-16 取用)。產生腳本的思路：以 Python `json.dumps` 逐行寫出，內容是自己寫的範例 | `session_meta`、兩個 `turn_context`(模型與 effort 以後者為準)、developer 訊息與 `# AGENTS.md`／`<environment_context>` 使用者訊息(harness,不顯示)、含 `<image>` 參照與 `input_image` 的使用者訊息、`event_msg` 的重複(`user_message`、`agent_message`、`task_complete`,不顯示)、`reasoning`(summary + 加密內容)、`function_call`(argv 的 `shell`)與 JSON 結果、`custom_tool_call`(`apply_patch`)、`local_shell_call` 與失敗結果(`Process exited with code 1`)、`web_search_call`、`token_count`(cached 已含在 input 內)、帶 `<oai-mem-citation>` 的 final answer、`channel: analysis`(不顯示) |

`message.timestamp`(毫秒)刻意和 entry 的 ISO 時間不同，測試才分得出取的是哪一個。OMP 的標題槽(`{"type":"title",…}`)寫在測試裡。

## Claude Code 的 `skill_listing`(`claude-code/skill-listing.jsonl`)

從作者 Mac 的對話紀錄**唯讀**錄製(2026-11-16),給聊天 slash 選單的 session 層測試(#15)。plugin／skill 的資料夾結構(原本的
`claude-plugins/home/`)已刪除:掃描改由主機服務的 `slash.list` 做(#783),app 的測試以主機回的清單扮演。

- **換成假值或刪掉**:作者自己寫的使用者層 skill(`apim-*`、`skill-creator-advanced` 等)拿掉(名稱、說明、digest);
  attachment 行的 uuid、session id、cwd、分支換成假值。增量行(`isInitial: false`)以錄製行為底改動。
- 存檔後以 `grep` 確認沒有真實的使用者名稱、主機名或專案名。

## Claude Code 模型目錄(`claude-code/model-catalog/`,#385)

`host-cache-cc.json`:作者 Mac 上 `~/.claude/cache/model-catalog/tok-*-cc.json`(Claude Code 的模型目錄快取，13 個模型含 Max 的使用量倍率徽章),組織 id 換成 `00000000-…-0001`,其餘原樣,2026-11-22。`public-catalog.json`:`https://downloads.claude.ai/model-catalog/v1/catalog.json` 的內容，只留 `surfaces.cc.model_selector_config`(去掉簽章與其他 surface),2026-11-22。只讀取來源，不改動。

## 中繼握手測試向量(#979)

| 檔案 | 來源 | 用來驗證 |
|---|---|---|
<<<<<<< HEAD
| `relay-handshake/vectors.json` | purrdr.host 的 `fixtures/relay-handshake/vectors.json` 原樣複本(2026-12-07,purrdr.host PR #264 分支 `integration/relay-pairing-host` commit `66684f1`,purrdr.host#ADR-0027 加 purrdr.host#ADR-0030 的 `host_public_key` 與 `fingerprint_mismatch`;**待 #264 合併後重新同步**;**不要手改**,規格改了就重新複製並看該目錄 README) | app 端 ML-KEM-768 加手寫 Noise NKpsk0 逐欄對拍(`RelayHandshakeVectorTests`):KEM 公鑰、解封裝的 shared secret、prologue、Noise 第一則、handshake hash、傳輸模式第一個密文、降級與竄改案例 |
| `relay-resume/vectors.json` | purrdr.host 的 `fixtures/relay-resume/vectors.json` 原樣複本(2026-12-07,purrdr.host master,purrdr.host#ADR-0029;**不要手改**,規格改了就重新複製並看該目錄 README) | 中繼接回與序號補送逐案對拍(`RelayResumeVectorTests`):明文框位元組(接回請求／回覆、有序號文字、ack)、分段與格式錯誤的處理、重送緩衝(上限、過期、ack)、接收端去重、ack 時機 |
| `relay-pairing/vectors.json` | purrdr.host 的 `fixtures/relay-pairing/vectors.json` 原樣複本(2026-12-07,位址的 tailnet 名稱由 `example-tailnet` 改成 `example` 以符合 `TestDataAnonymityTests`,其餘原樣;purrdr.host PR #264 分支 `integration/relay-pairing-host` commit `66684f1`,ADR-0030;**待 purrdr.host 合併後改為同步來源**,不要手改) | 純中繼配對(#1044):QR 連結格式、種類 11／12 明文位元組與格式錯誤的處理(`RelayPairingVectorTests`);限流時序是主機端的規則,app 不實作 |
