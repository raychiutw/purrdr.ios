# ADR-0020:只接 herdr Pane,以 Agent hook 加結構化來源與手機核准

日期:2026-12-01
狀態:已決定，尚未實作。補充 ADR-0013。

## 背景

讀 TUI 畫面判斷核准與串流並不可靠。改由主機啟動 Agent 可以拿到結構化介面，但會失去使用者已在 herdr Pane 裡跑的那個 session，而接手既有 Pane 是 Purrdr 的定位(ADR-0013)。實測顯示 Claude Code 的 hook 可以在 Pane 內的互動 TUI 取得分批文字並回答權限請求，所以不必二選一。

## 決策

- 不由主機啟動 Agent，只接 Pane;Pane 來源永久保留，是沒有 hook 時的退路。
- 畫面只看能力，不看 Agent 種類。串流與對話紀錄去重，列的身分不變。
- 第一版的範圍:

  | Agent | 來源 |
  |---|---|
  | Claude Code | 完整:分批文字、手機核准、提問 |
  | Antigravity | ~~只通知、不攔截~~ 見文末 2026-12-06 更新(#970):`PreToolUse` hook 手機核准;提問仍走 Pane 按鍵 |
  | Codex | ~~維持現狀，等 herdr#4649~~ 見文末 2026-12-07 更新(#1048):經共用 daemon 的手機核准與提問 |

- **手機核准**:等到有人回答為止，上限 24 小時或 Agent 允許的最大值;逾時退回看畫面送按鍵(只適用權限核准;提問見下方 2026-12-02 更新),**不自動放行**。手機與 TUI 先答先贏。每次核准綁請求識別碼;唯讀裝置不能核准。只提供允許一次、拒絕與 Claude 自己的選項。hook 出錯時立刻放手，讓 TUI 照常運作。
- hook 是 Agent「啟用」的一項(#1486 補遺):啟用時主機裝好、停用時撤掉,沒有單獨的開關或同意畫面。只增刪自己的項目;設定被鎖就不裝;只對 herdr Pane 內的 session 生效;hook 程式就是主機服務的執行檔。

## 考慮過但不採用

- **主機啟動並擁有 Agent**(Agent SDK、`codex app-server`、`agy -p`):拿不到既有 Pane，且產品內執行 Claude Code 另有條款問題。
- ~~**Antigravity 用 hook 攔截核准**~~(**已被文末 2026-12-06 更新取代**):`PreToolUse` 每個工具都觸發，攔截會讓每個工具都等手機。

## Consequences

- 會寫入 Agent 的設定檔，適用既有的可還原寫入規則。
- ADR-0013 的 2026-11-23 更新(Antigravity 權限提示等 herdr 修正)仍有效，直到 hook 判斷驗證通過。

## 更新(2026-12-02):提問(`AskUserQuestion`／`ask_question`)

**背景**:現版照著 TUI 畫面逐鍵操作:每勾一項就送一次鍵並鎖住全部選項;多選的「Type something」只會被勾選、打的字會無聲丟掉;看不到選項說明。改成勾選只留在裝置、送出時才整組交給主機。

**決策**
- **勾選是這台裝置的草稿**,以請求識別碼為鍵存在本機，提問結束就刪;不同步到終端機，也不跨裝置，先送出的算。
- **差異收在主機**:主機把各 Agent 轉成同一種提問(請求識別碼、題目、選項、說明、單選或多選),裝置只有一個「回答」請求;畫面不知道是哪一種 Agent。

  | | 讀題目 | 送答案 |
  |---|---|---|
  | Claude Code | `PermissionRequest` hook | hook 一次回傳 `updatedInput`(`questions`、`answers`) |
  | Antigravity | 對話紀錄(作答前就有) | 主機一次送完整串按鍵，送鍵前後核對畫面;對不上就停手、不重送。真 TUI 原型沒過就不開放 |

- **沒有結構化提問就到終端機答**:沒有 hook、主機服務太舊、逾時都一樣;不再逐鍵作答。權限與信任的按鍵回答不變(Codex 的提問見文末 2026-12-07 更新)。
- **已回答以對話紀錄為準**:hook 不知道自己有沒有贏，所以主機看到結果才回覆。與送出的不同就說明「已在電腦上回答」並顯示實際答案;逾時未確認就說明，不自動重送。自己答成功或在電腦上答掉的卡片立刻收掉(2026-12-11 更新),對話最底不留任何本機回音(2026-12-23 更新,#1593:回音的壽命靠推測對話位置,沒有必定結束的條件);答成功給一次成功觸覺,請求的狀態只以主機回報為準、內容以對話紀錄為準;沒人回答、Agent 就不再等了(`gone`)的也立刻收掉;沒生效或沒送到的結果(理由沒送到、別處先答、來不及、逾時、無法確認)先在卡片上說明,在畫面上顯示 5 秒後自動消失,也可以提早關閉(2026-12-25 更新)。
- **流程比照 Claude TUI**:一次一題加頁籤;單題單選點了就送，多題的單選點了自動前進，多選只切換;多題或有多選時最後是檢閱頁。「自行輸入」在題目內就地打字，多選時與勾選並存。「先討論」與「取消提問」(Antigravity 為「略過」,沒有「先討論」)分開。提問期間不能送一般訊息。
- 版面方向:題目與選項隨訊息捲動，頁籤與動作固定在底部、取代輸入框;實作時先做原型再定。

**依據**(Claude Code 2.1.333／2.1.334、Antigravity CLI 1.5.21 真 TUI,各測一次)
- `PermissionRequest` hook 等待時 TUI 照常顯示題目;TUI 先答後，晚到的 hook 結果被忽略，hook 行程不會被結束。`PreToolUse` 等待時 TUI 不顯示題目，所以不用。
- hook 一次回兩題、多選含自訂文字，全部採用。`deny` 加訊息時 Claude 繼續這一輪，效果等於「Chat about this」;TUI 的 Esc 會中斷整輪。
- Claude 的對話紀錄在作答前沒有題目;Antigravity 有。
- Antigravity 以按鍵回答兩題(多選、自訂文字、單選),模型收到正確答案。這次是逐步送鍵，整串連送未驗。

**考慮過但不採用**
- **每次勾選同步到終端機**(現版):慢、會鎖、重送會把勾選反過來。
- **Claude 的 `PreToolUse`**:電腦前的人看不到題目。
- **Antigravity 的 `PreToolUse` 攔 `ask_question`、回 `deny` 夾帶答案**:hook 沒有代答欄位，等於假裝拒絕;未驗。
- **主機啟動 `agy acp`**(T3 Code 的做法):可完整回答，但不能回答已在 Pane 裡跑的 TUI。

## 更新(2026-12-06):單獨的「開啟 hook」入口(#989)

原本 hook 只隨主機服務安裝(同一次同意),app 只有「關閉」;hook 沒裝成的主機(例如 0.56 之前配對的 SSH 主機)無處補裝。

- **現況**:`claude_hook` 是 Claude Code「啟用」的一項(見下方 #1486、#1487 補遺);原本單獨的 hook 開關、確認對話框與聊天裡的 `ClaudeHookOffer` 都已刪除。這一節其餘的設計決定(逐題確認、每次都問等)不再適用。

## 更新(2026-12-06):Antigravity 改為手機核准(#970、purrdr.host#207,取代上方「只通知」與「不採用 PreToolUse 攔截」)

purrdr.host 實測 Antigravity CLI 1.5.25:`PreToolUse` hook 可以擋下或放行 `run_command`,hook 等待期間 TUI 不顯示核准提示、逾時或沒有輸出就照 Antigravity 自己的規則。原本否決的理由(每個工具都觸發、全部都要等手機)用 matcher 只掛 `run_command` 解決,並且只在有裝置收請求時才等。

- **範圍**:Antigravity 的 `run_command` 以 kind `permission` 送到手機(`tool_input_json` 是 agy 的工具參數,指令在 `CommandLine`;`options` 一律空),只有「允許一次」與「拒絕」(含理由,與 Claude 的「拒絕並說明」共用同一張核准卡 `PermissionApprovalCard`)。提問仍走 Pane 按鍵(hook 無法代答)。
- **語意代價(啟用 Agent 前要讓使用者知道)**:手機收請求的期間,Antigravity 原本會自動執行的指令也會先送到手機;等你回答時,主機上看不到提問。逾時或沒有裝置在收,hook 不做決定,Antigravity 回到自己 TUI 的提示,**不自動放行也不自動拒絕**。允許後若 Antigravity 的安全審查仍要求確認,TUI 會再問一次。
- **開關與同意**:現況是 Antigravity「啟用」的一項(`agent_activation` 的 `antigravity_approval`,見 #1486 補遺),沒有獨立開關與同意畫面;預設是否啟用跟著「啟用 Agent」。
- **未驗證**:實機上 Antigravity 實際跑指令時手機卡片與主機端行為,待使用者驗證。

## 更新(2026-12-07):Codex 手機核准與提問(#1048、purrdr.host#211／#252／#253,取代上方「Codex 維持現狀」)

Codex 的共用 app-server daemon 讓主機服務能收到 Codex 的核准與提問(不需要 hook),主機端以同一組 `agent_requests` 送到裝置。**app 沒有為 Codex 另做一套畫面**,沿用核准卡 `PermissionApprovalCard` 與提問卡 `QuestionCard`。

- **能力旗標**:`welcome.features` 的 `codex_approval`(`AgentRequestFeature.codexApproval`、`AgentRequestsModel.supportsCodexApproval`,要與 `agent_requests` 同時有)。**旗標只代表主機服務版本會處理,不保證請求會來**:Codex 卡片只在 Codex TUI 連到共用 daemon 時才出現(Windows 與 `--no-daemon` 不會產生),沒有卡片不是錯誤、不顯示警告,Codex 照常在終端機詢問。app 不依 Agent 種類過濾卡片(沒有旗標的主機本來就不會送 Codex 請求)。
- **核准**:只有「允許一次」與「拒絕」,`options` 一律空;shell 指令的工具名稱是 `Bash`,`tool_input_json` 有 `command` 與 `cwd`(卡片顯示指令,下方一行顯示工作資料夾:`ApprovalText.workingFolder`)。套用修改是 `apply_patch`:**每筆 change 的欄位還沒有真實錄製**,`ApprovalText.preview(toolName:toolInputJSON:)` 認得「`changes` 是路徑為 key 的物件」與「帶 `path`／`file_path` 的陣列」兩種形狀並列出檔案路徑,其他形狀退回原文,不崩潰;拿到真實錄製後再校正。
- **提問**:`discuss_available` 為 false(不顯示「先討論」)、多題依序一題一個答案、選項附描述、不支援預覽與多選;`terminal_only` 為真時只顯示「到終端機回答」。主機沒有把 `isOther` 轉進協定,app 不提供自由輸入(待 purrdr.host 決定是否補欄位,另案)。
- **拒絕附理由**:Codex 的核准沒有理由欄位,主機服務把理由另以一則使用者訊息送進同一輪,結果在 `permission.answer.result.message_delivered`:`false` 時畫面說「已拒絕,但理由沒有傳給 Codex」(`AnswerOutcome.sentReasonNotDelivered`、卡片結果 `deniedReasonNotDelivered`)。理由去掉前後空白後超過 2,000 字元由主機拒收(`invalid_message`,請求仍在等):`AgentRequestError.reasonRejected` → `AnswerOutcome.reasonTooLong`,卡片保持開著並說明字數上限(核准卡的說明欄與輸入列的 `denyReasonTooLong` 兩處)。受 `deny_reason` 旗標管。
- **撤下**:與 Claude Code 相同(終端機先答 `answered_on_terminal`、手機先答、turn 結束、daemon 斷線或 Pane 消失 `gone`、逾時 `timed_out`,**逾時不自動允許**);`unconfirmed` 不會出現在核准卡。唯讀裝置的行為不變。
- **Claude Code 專屬的維持專屬**:hook 開啟入口以 Agent 種類判斷(`isClaudeChat`),Codex 的聊天不出現、也不去讀 hook 狀態。
- **Demo**:`-demoCodexRequests`(`DemoHost.Scenario.codexRequests`):notes(Codex,`w3:p1`)一開始有一張 Bash 核准卡,答了之後接著一張提問卡;拒絕並附理由時回報理由沒送到。UI 測試 `ConversationUITests.testCodexApprovalThenQuestionCards`。
- **未驗證**:真 Codex(macOS、共用 daemon)的核准與提問、兩邊先答先贏,待使用者實機驗證。

## 補遺(2026-12-08):Agent 設定單一呈現(#1148、spec #1144)

**只改呈現位置**(同意規則後來整個取消,見下方 #1486、#1487 補遺)。

- **啟用開關在 Agent 列表頁**(設定 > 主機 > Agent):每種 Agent 一組,列上就是 switch;下一列是就地展開的系統 DisclosureGroup(標籤「<Agent 名> Settings」),沒有第 4 層詳細頁,整合沒裝或剛裝失敗時(已啟用且偵測到)直接標「Needs Setup」,不必進到第 4 層才看得到(`AgentSetupPresentation.needsSetup`)。
- **整合安裝文案只有一份來源**:`AgentIntegrationCopy`(標題、各情境說明、唯讀說明、重開提示)。聊天卡片 `AgentIntegrationCard`、提問／核准卡入口 `TerminalAnswerIntegrationOffer`(重用同一張卡)與設定頁整合列共用它;失敗原因與手動指令仍由 `AgentIntegrationModel` 給。
- 聊天(動線 C)、新增聊天(動線 B)、新增主機引導的位置與行為不變。

## 補遺(2026-12-10):Agent 頁併入詳細頁、用量讀取在展開內(spec #1260、票 #1261)

延續 2026-12-08 補遺。設定最多 3 層(ADR-0025 補遺)後(展開內容後來也已簡化為單一開關加一句狀態,見 #1486 補遺):

- **Agent 詳細頁(第 4 層)併進 Agent 頁**:每種 Agent 一列(啟用開關加一句狀態,「Needs Setup」仍標在列上),**展開才看設定**,展開內依序「常用、用量讀取、進階」(#1265 實作,規則在 `AgentExpansionPlan`):**常用**是偵測結果、整合安裝狀態與提醒(需要設定時預設展開)、手機核准入口(Claude Code hook、Antigravity 手機核准);**用量讀取**是讀用量的開關(全 app 唯一,Antigravity 要先同意;Claude、Codex 走 API 沒有開關);**進階**是低頻的 Codex 標題設定與 Codex 啟動器(沒有低頻項目的 Agent 不顯示進階)。沒啟用的 Agent 只留偵測結果並請先開啟;唯讀裝置停用會寫主機的項目並說明。(取代原「整合與手機核准都收在進階」:需要設定的提醒不該藏在進階裡。)
- 「讀取用量」開關只在這裡(ADR-0028 補遺),不在主機頁與用量頁。

## 補遺(2026-12-19,#1486、spec #1483):啟用 Agent 取代逐項開關

- 設定頁的 Claude Code hook 開關、Antigravity 手機核准開關、Codex 標題設定與它們的同意畫面、關閉確認已刪;「啟用 Agent」就是同意(見 ADR-0002 同日補遺),主機依 `agent_activation.*` 登記裝好或還原。上面每次都問、不記住的規則,在設定頁不再適用;聊天裡的入口已於 #1487 改成狀態加「再試一次」(見下方補遺)。
- 手機核准與提問的行為(請求識別碼、逾時、拒絕並說明)不變。

## 補遺(2026-12-19,#1487、spec #1483):聊天裡的入口不再有同意流程

- 聊天讀不到對話的卡片、提問卡與核准卡「到終端機回答」的入口,改成呈現主機狀態加「再試一次」(= 再送一次 `agent_activation.enable`):「正在設定…」、失敗原因加可拷貝指令、被主機設定鎖住時白話說明且不給重試(只看每項的 `state`,原因碼只用來挑說明)。沒有同意畫面。
- Agent 整合的同意存放(每台主機一次)與「之後再說」、統一的「寫入主機設定」同意 sheet、Claude Code hook 的獨立開關與聊天入口一併刪除;`claude_hook` 是 Claude Code「啟用」的一項。理由同上方 #1486 補遺:啟用 Agent 就是同意,多支手機的啟用由主機記錄。
- 沒設定好的 Agent 在聊天出現時自動送一次啟用(不需要使用者再按);若是使用者在設定頁自己關掉的 Agent(使用者決定),啟用送出成功後這支手機的「啟用哪些 Agent」一併加上它,設定頁開關跟著開;啟用以各裝置為準、不跨裝置對帳。
