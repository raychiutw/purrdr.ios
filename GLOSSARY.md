# Purrdr(purrdr.ios)

在 iPhone／iPad 上看、回覆、操作主機上由 herdr 管理的 coding agent,並開終端機進那台主機。這份文件只定義本專案的共同語彙;同一個東西有多種叫法時挑一個，其餘列在 _避免_。UI 文字、型別名稱、測試名稱一律用這裡的詞。實作細節不寫在這裡。

herdr 自己的概念(Workspace、Tab、Pane、Agent 狀態)沿用 herdr 官方文件的英文名稱與定義。

## 詞彙歸屬(#884、spec #881)

三個 repo 各自定義自己領域的詞彙;ADR 各自編號。**跨 repo 引用寫 `repo#ADR-編號`**(例:`purrdr.host#ADR-0010`;沒有前綴的 `ADR-NNNN` 一律指本 repo)。搬到別的 repo 的 ADR 保留原檔號,新的 ADR 各 repo 接著自己的序號。標了 `_歸屬_` 的條目權威定義在對應 repo,本 repo 只在對方收下前保留原文。

| repo | 詞彙 |
|---|---|
| purrdr.host | 主機服務、主機橋接、主機 ID、HTTPS 埠、標準／自訂安裝、配對碼、裝置權杖、已配對裝置、待核准裝置、對話紀錄、事件日誌(已廢止)、Agent hook、主機外掛(日誌 ID 本 repo 沒有條目) |
| purrdr.server | Purrdr 後台、推播配對、主機在線狀態、通知種類、通知裝置、會員、訂閱 |
| purrdr.ios | 其餘 |

ADR 歸屬見 `docs/adr/README.md`。

## 連線

**主機**(Host):
使用者的一台電腦，上面跑著 herdr,app 透過某種連線方式連進去。一台主機有一種作業系統(macOS、Linux 或 Windows)和一種連線方式。**畫面文字、文件與程式一律稱「主機」**(2026-11-22 使用者決定,取代 2026-11-21 的「畫面說電腦」):頂列電腦圖示的主機選單、設定裡的主機清單、新增主機、範例主機都是這個詞。設定 tab 裡單台主機的頁面稱「主機首頁」(見下)。
_避免_:電腦(畫面與文件都不用,包含「這台電腦」「分享到電腦」;只有句子本身在說使用者的實體電腦、不是指某台已加入的主機時才可以出現,例如「在電腦上打開終端機」)、伺服器、機器、Device、Computer

用詞對應(2026-11-22 使用者決定,取代 2026-11-21 的版本):繁中畫面文字說「主機」「帳號」;文件、程式與型別用「主機」「使用者名稱」(`username`),畫面上的使用者名稱欄位仍叫「帳號」(英文 account,#331)。英文畫面文字維持 Host。**主機服務**在畫面稱「主機服務」(英文 Host Service;取代舊的「Purrdr 連線助理」,因為畫面已統一稱「主機」,不必另取比較白話的名字);推播用的主機外掛仍稱「通知幫手」。**Demo 主機**在畫面稱「範例主機」(英文維持 Demo Host)。#394 把 `StringCatalogTests` 對繁中「主機」的禁令反過來(改擋「電腦」)並更新字串。

**連線方式**:
app 連上主機的方式，分成 **Tailscale SSH**(由 Tailscale 依 tailnet 身分放行，不需金鑰或密碼)、**OpenSSH**(主機自己的 sshd,用金鑰或密碼;畫面上只稱「SSH」,內部值 `openSSH` 與同步格式不變,#477)與 **HTTPS**(經 Tailscale Serve 連到主機服務，用裝置權杖)。**前三種連線方式的功能一樣**(第四種中繼模式見下條,不支援登入 Shell 與檔案):主機服務必裝(ADR-0018),SSH 只當傳輸(經橋接連主機服務),不再有「SSH 少一些功能」;登入 Shell 在主機服務有 `login_shell` 能力時三種都能開(purrdr.host#208),只有主機服務安裝與連線測試(以及主機服務太舊時登入 Shell 退回的 SSH PTY)是 SSH 專屬。
_避免_:Transport、Auth mode(例外：網路傳輸層的型別沿用 `*Transport`,如 `URLSessionHostServiceTransport`、`PaneTerminalTransport`、`BackendTransport`,指收送位元組的那一層，不是連線方式)

**中繼模式**(Relay Mode,#979、purrdr.server ADR-0018／0019、purrdr.host ADR-0027):
第四種連線方式,經 purrdr 的中繼服務連到主機服務,不需要 Tailscale。只開放給營運者開通的會員(`GET /v1/members/me` 的 `relayMode`);沒開通或沒登入完全看不到。app 與主機之間端對端加密(外層 ML-KEM-768 加手寫的 Noise NKpsk0),中繼只看得到密文;握手後第一個加密訊息是裝置權杖,主機公鑰在啟用時釘住、之後不符一律擋下。主機設定只存配對金鑰的雜湊與釘住的主機公鑰(`RelayAddress`),金鑰只在主機上;中繼主機只存在這支裝置:不同步、不產生分享連結。不支援登入 Shell。選它時提醒「公司主機的監控可能標記這條長時間連到海外的加密連線,請先問 IT」。
_避免_:Relay(單獨使用)

**新增主機引導**(Add host guide):
新增一台主機時一頁問一件事、帶使用者在主機上做好準備並填完連線設定的流程，最後測試連線。編輯已存的主機不經引導(用主機編輯頁)。畫面上 OpenSSH 只稱「SSH」(與 Tailscale SSH 並列時也是,#477;程式內部與註解仍可稱原生 SSH)。
_避免_:精靈、Wizard、Onboarding(那是 app 第一次開啟的歡迎頁)

**主機身分確認**:
第一次以 SSH 連到一台主機時，使用者決定是否信任它出示的 host key,信任後記住它的指紋;之後指紋變了一律擋下。Tailscale SSH 由 tailnet 身分保證，不必確認。
**HTTPS 主機**(#903)沒有讓使用者確認的步驟,改為身分釘選:主機服務每次連線出示身分公鑰並以簽章證明(app 帶隨機挑戰),第一次看到就自動記住它的指紋,之後不符一律擋下、不能略過(舊版主機服務沒出示身分時不擋)。**中繼模式**主機則在配對時釘住主機的公鑰,之後握手對不上就失敗。
_避免_:配對(那是 HTTPS 的連線配對)、驗證主機

**目前主機**(Current host):
聊天列表看哪些主機：所有主機，或某一台主機。全 app 共用、存在本機;**在聊天與流量 tab 頂列的電腦圖示選單改它**(含「所有主機」;篩選某台時圖示有小圓點),數據用量等有主機範圍的畫面預設用它(主機首頁的用量區固定是那台主機)。那台主機被刪除時回到所有主機。目前主機是某一台時，它同時是選取中主機。**需要你的聊天與已釘選組一樣不受它篩選**:篩選某台時,別台主機需要你的聊天仍在列表裡(搜尋仍照常篩),避免返回鈕小點與橫幅指向找不到的聊天。
_避免_:主機篩選(舊稱,那是聊天 tab 上改目前主機的控制，不是另一個值)、全域主機

**選取中主機**:
檔案 tab 與新增聊天用的那一台主機:新聊天開在它上面、套用它的主題、它的錯誤佔滿畫面。存在本機，重新啟動後選回同一台。不決定聊天列表看哪些主機(那是目前主機):所有主機的 Agent 預設合併在同一個 Agent 列表。

**切換規則**(2026-11-22):聊天 tab 頂列的主機選單改**目前主機**——選某台時同時把選取中主機設成那台,選「所有主機」時選取中主機不變。檔案 tab 的主機選單**只改選取中主機**、不列「所有主機」,也不影響聊天列表;目前主機是「所有主機」時,檔案 tab 沿用上次的選取中主機。在設定 tab 瀏覽某台主機**不改**選取中主機與目前主機(ADR-0025)。
_避免_:目前主機、Active host

**主機圖示**(Host icon):
使用者替主機選的小圖，顯示在主機名稱前(主機清單、主機選單、Agent 列表的主機標示)，讓多台主機一眼分得出來。11 種(桌機、筆電、Mac mini、機架、PC、螢幕、開發板、遊戲機、家、雲、終端機)加「無」,沒選過是桌機。跟著主機同步(#243)。不取代 agent 頭像(那是 agent 種類)。
_避免_:主機類型、Server icon、主機頭像

**主機分享連結**:
把一台主機的連線設定(名稱、位址、埠、使用者名稱、連線方式、herdr 路徑與 session、host key 指紋;HTTPS 主機是名稱與 HTTPS 位址)編成 `purrdr://host?d=…` 的連結;QR code 的內容就是它。永不含私鑰、密碼、passphrase 或裝置權杖。匯入後仍要通過連線測試才儲存(HTTPS 主機要先在這支裝置連線配對)。
_避免_:匯出檔、Config QR、邀請連結

**Demo 主機**(Demo host):
app 內建、不連任何真實主機的模擬主機，內容是寫好的範例 Agent,讓還沒有主機的使用者(與 App Review)試用。畫面稱「範例主機」(英文 Demo Host)。它在 **Demo 模式**中出現,並一起出現幾台示範主機(Studio Mac、Build Box,演出多主機與連線中斷);兩者都不是使用者存下的主機，不在主機清單、不同步。
_避免_:假主機(那是測試用的)、Sample host、Mock host、Sandbox

**Demo 模式**(Demo Mode,#741):
全域的開／關。開啟時只有範例主機,真實主機與它們的聊天全部隱藏(不連線、不註冊推播、不同步);結束後真實主機回來。**入口只有兩處**:首次導覽頁的文字連結「開啟 Demo 模式」(「新增主機」是主按鈕),與設定 tab「一般」區的「Demo 模式」子頁開關(開啟前確認;Demo 中開關保持開啟,點它跳「結束 Demo 模式?」確認)。Demo 中每個 tab 都有「Demo 模式 · 結束 Demo」玻璃膠囊,疊在浮動 tab 膠囊正上方、不隨捲動消失,點了先確認;結束後有已存主機回聊天列表,沒有則回首次導覽頁。Demo 中新增並儲存自己的主機也會結束 Demo 模式。Demo 資料(聊天、送出的訊息、離線佇列)結束時清掉;app 重新啟動一律回到非 Demo。聊天空狀態、新增主機引導、設定 tab 的主機詳細頁都沒有 Demo 入口,也不會自動出現範例主機。
_避免_:試用 Demo、移除範例主機(舊入口與舊稱)

**Tailscale 重新驗證**(Tailscale check):
Tailscale SSH 的規則要求連線端定期在瀏覽器重新登入 Tailscale(Tailscale 稱 check mode)。主機給一個驗證網址，驗證完連線才會繼續。UI 稱「Sign In to Tailscale」。
_避免_:二次驗證、2FA、re-auth

**主機服務**(Host service):
定義見 purrdr.host 的 `GLOSSARY.md`「主機服務」(raychiutw/purrdr.host)。
_歸屬_:purrdr.host(`purrdr.host` 已收下,本 repo 只留指向)

**主機橋接**(Host bridge):
定義見 purrdr.host 的 `GLOSSARY.md`「主機橋接」(raychiutw/purrdr.host)。
_歸屬_:purrdr.host(`purrdr.host` 已收下,本 repo 只留指向)

**主機 ID**(Host ID):
定義見 purrdr.host 的 `GLOSSARY.md`「主機 ID」(raychiutw/purrdr.host)。
_歸屬_:purrdr.host(`purrdr.host` 已收下,本 repo 只留指向)

**HTTPS 埠**(HTTPS port):
定義見 purrdr.host 的 `GLOSSARY.md`「HTTPS 埠」(raychiutw/purrdr.host)。
_歸屬_:purrdr.host(`purrdr.host` 已收下,本 repo 只留指向)

**標準安裝／自訂安裝**(Standard install／Custom install):
定義見 purrdr.host 的 `GLOSSARY.md`「標準安裝／自訂安裝」(raychiutw/purrdr.host)。
_歸屬_:purrdr.host(`purrdr.host` 已收下,本 repo 只留指向)

**連線配對**:
讓一支裝置可以用 HTTPS 連上某台主機的授權流程：主機顯示 QR code,裝置掃描後取得裝置權杖。
_避免_:推播配對(那是推播用的)、Login、Register

**配對碼**(Pairing code):
定義見 purrdr.host 的 `GLOSSARY.md`「配對碼」(raychiutw/purrdr.host)。
_歸屬_:purrdr.host(`purrdr.host` 已收下,本 repo 只留指向)

**裝置權杖**(Device token):
定義見 purrdr.host 的 `GLOSSARY.md`「裝置權杖」(raychiutw/purrdr.host)。
_歸屬_:purrdr.host(`purrdr.host` 已收下,本 repo 只留指向)

**已配對裝置**(Paired device):
定義見 purrdr.host 的 `GLOSSARY.md`「已配對裝置」(raychiutw/purrdr.host)。
_歸屬_:purrdr.host(`purrdr.host` 已收下,本 repo 只留指向)

**待核准裝置**(Pending device):
剛用配對碼配對、還要由已核准且非唯讀的裝置同意才能使用的裝置(#904;定義見 purrdr.host 的 `GLOSSARY.md`)。app 的兩端:新裝置顯示「等待同意」與 6 位數**驗證碼**(只在新裝置上,不送到核准裝置);核准的人在已核准裝置上**輸入**新裝置畫面上的驗證碼再按允許,不是比對兩邊畫面。第一台裝置直接通過;唯讀裝置沒有核准動作;拒絕或 10 分鐘沒人同意,新裝置看到明確結果並要重新取得配對碼。
_歸屬_:purrdr.host(本 repo 只記 app 端的畫面行為)

## herdr

**Workspace**／**Tab**／**Pane**:
herdr 的三層結構:Workspace 底下有 Tab,Tab 切成多個 Pane;Pane 是真正的終端機。定義以 herdr 官方文件為準。

**Agent**:
在某個 Pane 裡被 herdr 偵測到的 coding agent 程序，例如 Claude Code、Codex。
_避免_:Bot、Assistant、Session

**Agent 種類**(Agent kind):
herdr 給每種 Agent 的正式名稱，例如 `claude`、`codex`、`agy`、`opencode`;herdr 接受的別名(例如 `antigravity`、`open-code`)一律視為同一個種類。herdr 回報了但 Purrdr 認不得的字串是「其他種類」,照原文顯示。
_避免_:Agent 類型、Agent type、integration、執行檔名稱

**Codex 標題設定**:
主機上 Codex 的一項設定。開啟後,從 Purrdr 新開的 Codex 聊天也能顯示即時狀態、用手機核准。開啟前要先同意(會改 Codex 的設定檔與 Purrdr 的一份小紀錄),隨時可以還原;已經開著的 Codex 要重開才會生效。畫面在主機設定 › Agent › Codex。
_避免_:Codex 標題、thread ID 設定、pane title

**Agent 設定檔**(Agent profile):
某一種 Agent 種類在 Purrdr 裡的規則與能力：怎麼顯示、對話紀錄怎麼讀、輸入規則、畫面怎麼解析、session 規則，以及每項規則驗證過的 Agent 版本。沒有的能力就是沒有(畫面不提供)。認不得的種類用通用設定檔。
_避免_:Driver、Adapter、Agent 外掛

**Agent 狀態**:
herdr 回報的 `blocked`／`working`／`done`／`idle`／`unknown`。UI 上 `blocked` 稱為「需要你」。

**對話時間軸**(Conversation timeline):
聊天畫面上有序的列，由對話紀錄的增量維持(只用 Foundation,在可攜核心)。每一列出現時就分配身分，之後永不改變;新內容只有新增、原地更新、往上補舊訊息三種變化，不整份重組。工具串以第一個步驟命名，後續步驟只原地更新那一列，所以展開狀態不會因為多一個步驟而消失。重複的行去重，捨棄過舊訊息後留下的列身分不變。回音(已送出、還沒寫進對話紀錄的訊息)也是一列:對話紀錄確認它時，原地變成正式訊息，列身分沿用回音的。每一筆變更帶原因(使用者送出、Agent 回覆、載入舊訊息、重新整理);往上補的列另標為「往上補」。列的展開狀態與 Markdown 解析結果存在時間軸這一側，不存在畫面元件裡。
_避免_:列表重組、Rebuild

**對話紀錄**(Transcript):
定義見 purrdr.host 的 `GLOSSARY.md`「對話紀錄」(raychiutw/purrdr.host)。
_歸屬_:purrdr.host(`purrdr.host` 已收下,本 repo 只留指向)

**游標**(Cursor):
主機服務在聊天通道的快照與增量裡給的位置記號;裝置原樣帶回、不解讀，用來接續增量或往前翻頁。游標失效時主機重送快照(ADR-0024)。
_避免_:序號、offset、日誌位置

**事件日誌**(Event log):
定義見 purrdr.host 的 `GLOSSARY.md`「事件日誌」(raychiutw/purrdr.host)。
_歸屬_:purrdr.host(`purrdr.host` 已收下,本 repo 只留指向)

**對話副本**(Conversation replica):
已廢止(ADR-0024)。手機改為只快取看過的內容供離線瀏覽，不保證完整。
_避免_:新程式碼與文件不再使用這個詞

**Agent hook**(Agent hook):
定義見 purrdr.host 的 `GLOSSARY.md`「Agent hook」(raychiutw/purrdr.host)。
_歸屬_:purrdr.host(`purrdr.host` 已收下,本 repo 只留指向)

**手機核准**(Phone approval):
在裝置上回答 Agent 的權限請求，與主機上的 TUI 先答先贏;沒有人回答不會自動放行(ADR-0020)。
_避免_:自動核准、授權

**提問**(Question):
Agent 停下來請使用者選擇或填寫的一組題目，可能有多題、可單選或多選。回答與主機上的 TUI 先答先贏，以對話紀錄的結果為準(ADR-0020)。
_避免_:問題(和故障混淆)、手機核准(專指權限請求)

**提問卡**(Question card):
聊天裡讓使用者看題目、選答案並一次送出的畫面。送出前的選擇只在這台裝置。
_避免_:問題卡、需要你卡

**對話紀錄來源**(Transcript feed):
一個聊天持續從它的對話紀錄取得增量的來源:綁定 Agent 的 session、開啟時讀檔尾、跟隨最新、往前補讀、修剪過舊的內容，並還原與寫入本機快取。對外只交出帶原因的增量(新增、往上補、整份換掉),由聊天套到對話時間軸;換了 session 或已經過期的讀取結果在它內部丟掉，不會交出去。
_避免_:對話紀錄工作階段(和 Agent 的 session 混淆)、對話紀錄視窗(和 app 的視窗混淆)

**跟隨最新**(Follow latest):
聊天列表在底部時，新內容進來會自動捲到最新。只有使用者手勢能關掉;捲回底部附近時重新打開;程式造成的捲動只能打開，不能關掉。
_避免_:自動捲動、Auto-scroll、置底

**Agent 檔案參照**(Agent file reference):
從對話紀錄解析出、Agent 碰過的一個主機檔案：做了什麼(新建、覆寫、修改、讀圖片、工具結果帶的圖、產生圖片)、主機上的絕對路徑，以及對話紀錄當時記下的內容或修改摘要、大小(可能沒有)。只來自對話紀錄，不連主機。
_避免_:附件、Attachment、檔案連結

**檔案卡片**(File card):
聊天裡顯示一個 Agent 檔案參照的卡片：檔名、路徑、類型，與寫入的內容或修改摘要。離線也看得到，因為內容來自對話紀錄。圖片的卡片(圖片卡片)另外經主機取檔顯示縮圖;PDF 在自動載入上限內也顯示第一頁縮圖，其他種類顯示檔案類型圖示。使用者送出的檔案在使用者泡泡裡以縮小的檔案卡片顯示。
_避免_:檔案預覽、附件卡、File bubble

**主機取檔**(Host file fetch):
app 從主機讀 Agent 碰過的檔案(圖片縮圖;點開其他檔案時下載到 app 的快取，以 QuickLook 預覽、可分享，上限 25 MiB):先查狀態(存在、大小、版本),再依版本分塊讀取;檔案的版本變了就重讀。只讀 Agent 工作目錄之下(工作目錄是根目錄、家目錄或它的上層時不算),或 Agent 在對話紀錄中自己寫出的路徑(訊息文字、工具呼叫的檔案路徑、圖片生成與 MCP 圖片;使用者 prompt 與工具結果不算)且在系統暫存目錄、Purrdr 上傳或這段對話紀錄的附檔資料夾，或使用者 prompt 裡位在 Purrdr 上傳之下的路徑(使用者自己送出的圖片與檔案;prompt 裡的其他路徑仍不算);主機端解析 symlink(Windows 也解析 junction,路徑不分大小寫)後再檢查一次，開檔後再核對;排除清單(SSH 金鑰、雲端與套件憑證、keychain、瀏覽器設定、shell 歷史、`.env`、Purrdr 主機服務與推播配對資料夾等)一律不讀。圖片超過 8 MiB 不自動載入，等使用者點擊。
_避免_:下載、檔案傳輸、SFTP、主機檔案(那是 Purrdr 自己的設定檔讀寫);在主機上自己找檔案、管理檔案是「主機檔案管理」,不是主機取檔

**主機檔案管理**(Host file management,0.59.0 已實作):
使用者在檔案 tab 對一台主機做完整的檔案操作:瀏覽、上傳、下載、刪除、重新命名、新增資料夾、移動、複製、編輯文字檔。與主機取檔(只讀 Agent 碰過的檔案)是兩種權限:範圍是「允許的根目錄」(預設只有家目錄,使用者在主機上可再加入),仍套用排除清單;每台主機一個開關、預設關,第一次開啟要使用者同意;唯讀裝置只能瀏覽與下載。SSH、HTTPS 與中繼主機行為一致,都經主機服務。允許的根目錄只能在主機上設定,手機不能擴大自己的範圍;排除清單裡的項目不出現在列表。刪除是永久刪除(資料夾要再確認一次),主機端留稽核;編輯文字檔遇版本不符就拒絕寫入;經中繼的大檔先提示再限制,以保護中繼額度。
_避免_:SFTP、檔案傳輸、遠端檔案系統

**圖片檢視器**(Image viewer):
點開聊天裡任何一張圖片(使用者送出的或 Agent 的)時的全螢幕檢視：可縮放、往下滑關閉、左右滑看同一則訊息的其他圖片、分享。
_避免_:圖片預覽、Lightbox、相簿

**訊息內路徑**(Path in message):
Agent 訊息文字中的主機絕對路徑(POSIX 或 Windows 磁碟機路徑;含空白的要包在反引號或引號裡)。顯示成可點，點了才經主機取檔，以檔案卡片的開啟流程在 app 內開;網址、`~` 與相對路徑不算。app 與主機服務用同一套規則判斷，所以它也算「Agent 寫出的路徑」(工作目錄以外仍只限暫存、上傳與附檔資料夾)。
_避免_:檔案連結、file URL

**主機更新來源**(Host updates):
每台主機一個，收 herdr 的事件並維持那台主機最新的快照;Agent 列表與聊天畫面都從它讀，不各自讀快照。
_避免_:輪詢器、Poller、事件迴圈、Event loop

## Agent 列表

**Agent 列表**:
所有主機的 Agent 合併成的一個列表，是 app 的首頁。只有 Spaces 一種呈現(沒有檢視切換)。
_避免_:Chat list、Inbox、Home

**頂列**(Top bar):
四個第一階 tab(聊天、檔案、流量、設定)頁面最上面共用的系統導覽列(#475、#499、#615,spec #612):系統大標題(文字等於 tab 名稱)、右側由系統合成的 [電腦圖示｜＋] 膠囊(沒有頭像鈕)、有搜尋的 tab 用系統搜尋欄;往下滑由系統收合。「＋」依 tab 而定(新增聊天、上傳、新增主機,流量沒有);電腦圖示點開選主機,篩選某台時右上角有小圓點;帳號從設定 tab 的帳號卡進入。聊天畫面、終端機等第二層畫面的標題列不是頂列。
_避免_:自繪頂列(頂列就是系統導覽列的元件,不自己畫)、主機選單膠囊(舊的三份主機選單已刪除)

**主機首頁**(Host home):
設定 tab 的主機清單點進去的那台主機的單一頁(#742 方案 B「攤平首頁」;#851 起從設定根頁的主機清單推入,標題是主機名稱):一頁長清單,區塊由上到下依常用度——連線狀態、用量、主機通知、Agent、工具(登入 Shell、分享)、主機服務(已存且已確認的主機,含 SSH 橋接)、主機(名稱、連線設定、外觀、進階)、移除主機(最底)。**不設層數上限**(ADR-0025,取代 #742 的「最深 2 階」):往下一律 push,每層有標題與父頁(`SettingsRoute`)。通知、Agent、主機服務、已配對裝置、名稱、外觀、進階各有子頁(#854、#855),用量沒有子頁,圓環卡與「開啟用量讀取」都在首頁用量區(#743)。**沒有「設定」與「編輯」兩個入口**:連線方式、位址、登入、配對碼、測試連線(主機指紋、herdr 路徑、公開金鑰在其中的「進階」)在「連線設定」頁。移除主機只有首頁最底一個入口,置中的紅字列。
_避免_:這台主機的設定、編輯主機(舊的兩個並列入口,已移除)、主機總頁、主機設定頁

**即時動態**(Live Activity):
鎖定畫面上的一張卡,列出最多 5 個 Agent 的狀態,「需要你」排最前。你可以滑掉它;滑掉後內容沒變不會自己回來,內容變了或在設定的「即時動態」按「重新顯示」才會再出現。系統設定裡關掉即時動態時,設定頁會告訴你去哪裡打開。只顯示種類、狀態與主機名稱,不含對話內容。
_避免_:動態島(那是另一個系統功能)

**主機通知**(Host notifications):
一支裝置對一台主機的通知開關、要收的通知種類與傳送測試通知,**在這台主機的通知頁設定**(#742、#854;設定根頁的「一般 › 通知」列出各主機、點進同一頁)。帳號層級只有「通知裝置」(清單、改名、遠端關閉);主機同步的開關在帳號頁(#853);Purrdr Plus 頁的功能列把「主機同步」列成純說明(不可點、不是開關,已訂閱的說明加「到帳號頁開啟」),因為它是 Plus 的付費功能、付費牆要如實揭露(App Store 3.1.2)。主機通知需要登入帳號:沒登入時主機通知區塊顯示「需要登入帳號」與直接推入帳號登入頁的動作,登入後返回就回到原頁。
_避免_:帳號頁的通知、通知頁(舊的帳號通知子頁與主機通知子頁,已移除)

**Spaces**:
Agent 列表唯一的呈現(#275、#501):以 workspace 為單位:每台主機的每個 workspace 一段，段落標題是「主機 · workspace」,段內每個 Tab 一列。點 Tab:只有一個 Pane 直接開(Agent 開聊天、其他開 Pane 終端機),多個 Pane 開那個 Tab 的版面圖。UI 稱「Spaces」,繁中也保留英文。
_避免_:Workspace 檢視、Grouped view、Workspace 群組(#103 的可收合群組已移除)

**聊天排序**(Chat sort):
Agent 列表(已釘選組以外)的排列方式,在聊天 tab 頂列電腦圖示選單選,四項:**需要你優先**(預設)、最近活動、主機、名稱。「需要你優先」是順序而非分段:需要你 → 進行中 → 完成與閒置,同狀態內最近活動在前(規則集中在 `ChatStatusOrder`,即時動態共用);「主機」依主機名稱排列但不畫主機段落標題。存在這支裝置,重新啟動後記得;不影響已釘選組。**需要你的聊天不受目前主機篩選**,所以篩選某台時別台需要你的聊天仍在列表。
_避免_:篩選(篩選是目前主機)

**已釘選**(Pinned):
使用者在這支裝置上釘到 Agent 列表最前面的聊天，自成一組、不論 Agent 狀態。只存在這支裝置。**目前列表沒有釘選的入口**(#501 移除 Agents 檢視與列的滑動動作、#502 的新列版型沒有圖釘;釘選偏好與動作程式碼還在,等需要時接回)——要新增釘選功能前,先決定它在新列上的呈現。
_避免_:Favorite、置頂、Starred

**未讀**(Unread):
聊天在這支裝置上次開啟之後，Agent 又有了新的回覆(自己送出的訊息不算)。未讀的「完成」才標示，已讀的完成視為閒置。
_避免_:New、Unseen、Badge

**需處理數量**:
有「需要你」或未讀 Agent 的 workspace 數。
_避免_:Badge count、Notifications

## 方案用量

**方案用量**(Plan usage):
某種 Agent 的服務方案(例如 Claude 的 Pro／Max)的 5 小時與 7 天額度在一個用量週期內已用掉的比例與重置時間。屬於服務方案，不屬於主機：主機只是讀取它的地方，同一個方案在不同主機讀到的是同一份。只在使用者打開用量畫面、進聊天、手動重新整理，或 Agent 做完一輪時查詢;查詢不開對話、不送訊息(ADR-0023,尚未實作;現行版本只在打開畫面或重新整理時查)。
**畫面稱「用量」**(2026-11-22 使用者決定,取代先前「額度」的決定):主機首頁的「用量」區塊、聊天面板的「方案用量 · 主機名」、所有主機用量頁的「用量顯示:已用／剩餘」與「開啟用量讀取」都用這個詞。**兩個詞各一義(ADR-0028)**:「開啟用量讀取」是同意 Purrdr 在主機上設定好讀取方案用量;「用量顯示」只指已用／剩餘的顯示偏好,不用來指同意讀取。週期名稱只有一組(5 小時、每週),頂列環與圓環卡相同;英文維持 Plan Usage。不要和**網路流量**(Purrdr 與主機之間的傳輸量,見下)混用——「用量」只指訂閱額度,傳輸量一律稱「流量」。
_避免_:額度(畫面不用)、Usage(英文畫面以 Plan Usage 區分)、流量(那是網路流量)、context 用量與 token 數(那是 context,不是方案用量)

**用量週期**:
服務方案計算方案用量的時間範圍，例如 5 小時、每週;各有自己的重置時間。有的方案依模型群組分開計算(例如 Antigravity 的 Gemini 群組與第三方模型群組各有 5 小時與每週),同一個用量週期會有多份。
_避免_:視窗(那是 iPad 的 app 視窗)、Window

**用量圓環卡**(Usage ring card,#743):
全 app 唯一的方案用量呈現(聊天面板的 Context 用量也用同一種卡,標題「Context」、下方是 token 數,#873)——一個用量週期一張:大圓環、中央百分比與「已用」或「剩餘」(依「用量顯示」偏好,在所有主機用量頁頂切換,ADR-0028),圓環下方是用量週期(粗體,例如「7 天」,英文 Weekly)與重置時間(例如「週六 07:00 重設」);顏色依已用比例(70% 起橙、85% 起紅)。出現在**主機首頁的「用量」區**(這台主機有多個 Agent 時,區塊最上面是 Agent 選擇;下拉才重新查詢)與**聊天面板**的「方案用量 · 主機名」;**主機首頁沒有用量子頁**(跨主機的是「用量頁」,見下),「開啟用量讀取」(同意修改主機設定)在主機首頁就地完成、圓環卡原地出現。VoiceOver 念成一句:「Claude Code, 7 天, 已用 28%, 週六 07:00 重設」。
_避免_:用量條(舊的進度條呈現已移除)、額度卡

**用量頁**(Usage page):
設定根頁裡跨主機看方案用量的頁面:依 Agent 分段，同一個帳號在多台主機只列一次，不同帳號各自列出、不加總(ADR-0023)。
_避免_:用量子頁、Limits、額度頁

**用量環**(Usage ring,#513):
聊天頂列右上 [用量環｜⋯] 膠囊裡的小圓環，顯示這個聊天「最需要注意的一項」——context、目前工作階段(5 小時)、每週限制中已用比例最高者;顏色沿用 context 門檻(70% 起橙、85% 起紅);都沒有資料時仍在、畫成空環(#617)。一進聊天先是系統環形載入動畫(`ProgressView`,#644:「用量讀取中」,讀到第一次結果前),資料到了換成百分比環、讀不到(沒有用量、未安裝、舊版主機服務、錯誤)換成空環;三種狀態圓圈位置與大小一致、不造成版面位移,載入中也能點開面板。點了開**聊天面板**。
_避免_:用量圓圈、進度環、Context 圓環(列表每列右欄的小圓環是 context 圓環，那是另一個東西,只顯示 context)、額度環

**聊天面板**(Conversation panel,#513、#617):
點用量環開出的面板,合併原本的用量 sheet 與 iPad 右側 Inspector。iPad／寬視窗是錨在用量環下方的 popover(系統寬度),iPhone(compact)是 sheet(medium／large、左上 X)。內容:「這個聊天」的 Context 卡片、「方案用量 · 主機名」的用量圓環卡(5 小時、7 天各一張,#743)、更新時間(數字跟著「已用／剩餘」設定),只有這兩塊(#712);模型與投入程度、權限模式、做完再送、待辦、背景子 Agent 只從「⋯」選單進入;右上重新整理。標題「Usage & Context」。選單列快捷鍵(Option-Command-I)是「Show Usage & Context」。取代舊的聊天標題面板(#349,已移除)、用量 sheet 與 Inspector。
_避免_:Inspector、側欄、用量 sheet、標題面板、狀態 sheet

## 聊天畫面

**聊天標題**(Conversation title,#739 起):
聊天畫面頂端沒有標題——不顯示 Tab 名稱與狀態副標題，頂端只有返回鈕與右上 [用量環｜⋯] 膠囊。Tab 名稱仍設成系統標題文字，只給 VoiceOver、iPad 視窗標題與下一頁的返回鈕用(畫面上看不到)。離線與重新連線由對話上方的橫幅說明(「Reconnecting…」)，連線正常時什麼都不顯示。全 app 同樣:頁面往下捲、大標題收合後不留小標題(第一階 tab 在頁面最上面時大標題照舊)。
_避免_:標題膠囊、標題膠囊面板、標題按鈕、狀態面板、副標題、小標題

**「⋯」選單**(More menu,#515):
聊天頂列右上的選單，三段、每項有副標顯示目前值，點了開各自的 sheet(「顯示版面」是往右推入的下一頁,#619):(1)用量與 Context、權限模式、模型與思考深度、做完再送;(2)待辦、背景子 Agent(沒有資料時不列);(3)Pane 終端機、Git 變更、顯示版面。取代舊的標題面板。
_避免_:更多選單(畫面英文是 More,但詞彙用這個)、標題面板

**輸入列**(Composer):
聊天底部浮在內容上的輸入卡片，兩態:**收合**(一行放得下、沒有換行、沒有附件)一列「加入、輸入框、送出」;**展開**(需要第二行、有換行或有附件)上方整寬輸入框、下方一列加入、模型膠囊、送出。**聚焦本身不展開**;從展開回收合有遲滯(單行填滿超過 90% 先維持展開)。
_避免_:聊天輸入框(單指裡面的文字框時才用)、訊息框、Input bar

## 網路流量

**網路流量**(Data usage):
Purrdr 與各台主機之間的傳輸量(SSH／HTTPS 送出與收到)，依日期、網路種類(Wi-Fi、行動網路、其他)、主機與用途統計。只存在這支裝置，主機上其他程式的流量不算。入口是底部第 4 個 tab「流量」(頁面大標題「流量」,與 tab 名稱一致;2026-11-22 由「數據用量」改名,原本設定頁的入口移除);英文 tab 與大標題是 Traffic,圖表標題是 Traffic(流量),英文不用 data usage。
_避免_:數據用量(舊稱)、Bandwidth、用量(那是方案用量,訂閱的額度)

## 視窗

**視窗**(Window):
iPad 上 app 的一個視窗，有各自的導覽狀態(列表選取、開著的聊天);主機與 Agent 列表所有視窗共用。新視窗開的聊天標題是「Agent 名稱 · 主機」,不在前景時自訂控制調暗。UI 一律稱「視窗」。
_避免_:Scene、分頁(Tab 是 herdr 的層級)


## 隱私

**App 鎖**(App Lock):
開啟後，冷啟動與離開超過 1 分鐘再回來時，要以 Face ID／Touch ID(失敗可改用裝置密碼)解鎖才看得到內容;多工切換畫面遮蔽內容。設定只存在這支裝置。
_避免_:螢幕鎖、隱私鎖、Passcode lock

**診斷記錄**(Diagnostic Log):
設定裡一份只存在這支手機的記錄,包含閃退(中止前寫下的例外名稱與原因的雜湊,加上下次啟動 MetricKit 交出的閃退報告:錯誤類型、訊號、終止原因、呼叫堆疊與版本,以報告時間與內容去重;兩者以時間與版本對得上同一次,一律記錄)、聊天捲動卡頓、顯示給使用者的錯誤(只記錯誤類別、錯誤碼與發生的畫面,不記訊息原文)與連線事件(撥號、中斷原因、網路切換、重撥決策,SSH 與 HTTPS 都記;主機只以這份記錄內的匿名序號表示,例如「主機 2」);卡頓、錯誤與連線事件受「操作記錄」開關控制;使用者按分享才會送出,清除作用在整份。不含對話內容、主機位址、權杖或檔案內容。
「操作記錄」(Operation Log)是這份診斷記錄的開關名稱。
_避免_:Crash log、錯誤報告、卡頓記錄(只指其中一種時才用)

## 終端機

**Pane 終端機**:
接到某個 herdr Pane 的終端機畫面(畫面繁中稱「終端機」,英文稱「Pane Terminal」;領域與程式碼仍用「Pane 終端機」,#711)。在對話右上「更多」選單進入;**畫面顯示時以手機尺寸接上、離開即還原主機上 Pane 的尺寸**(#357)。底下有 herdr 的 Pane,所以主機上同一個 Pane 的狀態、輸出與別的裝置都看得到。
_避免_:命令列、Console、Terminal(單獨使用時分不出是 Pane 終端機還是登入 Shell)

**登入 Shell**(Login shell):
直接在主機上開的一般 shell,背後沒有 herdr Pane;入口在主機詳細頁的「工具」區(SSH 主機,或 HTTPS 主機且主機服務有 `login_shell`;唯讀裝置沒有入口)。由主機服務持有(purrdr.host#208):**離開畫面、進背景或斷線不會結束它**,只是放開,回來時接上同一個並重播離開期間的輸出;**手動關閉才結束**(關閉鈕要確認)。每台裝置最多同時 3 個,只有開它的裝置看得到、操作得了。主機服務沒有這個能力時(舊版)維持 SSH 的 PTY(掛斷就結束)。尺寸本來就配合手機,不影響主機上任何 Pane。與 Pane 終端機的差別:Pane 終端機看的是 herdr 管理的 Agent 或 shell Pane,登入 Shell 是這支手機自己開的一條 shell。
_避免_:Raw SSH、Console、Pane 終端機(那是接到 herdr Pane 的)

**輸入元件**(Terminal input view):
Pane 終端機與登入 Shell 接收鍵盤輸入的 Purrdr 元件，放在遠端游標格子上;鍵盤焦點在它身上，不在終端機模擬器。組字期間不送任何東西，確認的文字與按鍵才送到遠端。
_避免_:隱藏輸入框、Key catcher、SwiftTerm 輸入

## 輸入

**組字**(Composition):
用輸入法(注音、拼音、日文等)打字時，選字確認前的暫時文字與其狀態。確認(選字、按 Return)才變成真正的輸入;系統結束組字時，組字文字不含注音與聲調就當確認的文字送出(注音點候選字),含注音就放棄;Purrdr 自己結束組字時一律放棄，不送出。
_避免_:預編輯、Preedit、Marked text(UIKit 的實作名稱，只在程式碼對應 UIKit API 時用)

**組字浮層**(Composition overlay):
終端機畫面上，把組字文字畫在遠端游標格子的那一層;確認或放棄組字後消失。
_避免_:預覽框、IME 浮窗、Inline preedit

**停止列**(Stop bar):
agent 工作中或有停止結果時，聊天輸入卡片最上面的那一列;放停止鈕、停止中與停止或強制結束的結果。
_避免_:停止按鈕列、中斷列、狀態列、Toolbar、Stop banner

**強制結束**(Force Quit):
經使用者確認後對工作中的 agent 送出 Ctrl-C;可能結束 agent 程序，和只送 Esc、中斷這一輪的「停止」不同。
_避免_:強制停止、終止、Kill、中斷(中斷是停止的說法)

**上傳到主機**(Host upload):
聊天輸入列把使用者挑的圖片或檔案放到主機的 Purrdr 上傳資料夾(系統暫存目錄底下的 `purrdr-uploads`,Unix 後接 uid;舊版在 `~/.purrdr/uploads`),再把主機上的絕對路徑放進 prompt;圖片在送出時上傳，檔案挑好就上傳、路徑插入輸入框。SSH 與 HTTPS 主機共用同一個介面。
_避免_:附件上傳、傳檔、SFTP、檔案傳輸(主機取檔是反方向)

**展開編輯**(Expanded composer):
從聊天輸入列打開的大編輯畫面(large sheet),編輯同一份草稿;畫面本身稱「展開畫面」。
_避免_:全螢幕編輯、Fullscreen editor、大輸入框

## 推播

**Purrdr 後台**(Backend):
定義見 purrdr.server 的 `GLOSSARY.md`「Purrdr 後台」(raychiutw/purrdr.server)。
_歸屬_:purrdr.server(`purrdr.server` 已收下,本 repo 只留指向)

**主機外掛**(Host plugin):
定義見 purrdr.host 的 `GLOSSARY.md`「主機外掛」(raychiutw/purrdr.host)。
_歸屬_:purrdr.host(`purrdr.host` 已收下,本 repo 只留指向)

**推播配對**:
定義見 purrdr.server 的 `GLOSSARY.md`「推播配對」(raychiutw/purrdr.server)。
_歸屬_:purrdr.server(`purrdr.server` 已收下,本 repo 只留指向)

**主機在線狀態**(Host presence):
定義見 purrdr.server 的 `GLOSSARY.md`「主機在線狀態」(raychiutw/purrdr.server)。
主機服務送心跳,與 app 用 SSH 或 HTTPS 連線無關(舊說法「SSH 主機沒有在線狀態」已過時,#932)。
_歸屬_:purrdr.server(`purrdr.server` 已收下,本 repo 只留指向)

**通知種類**(Notification kind):
定義見 purrdr.server 的 `GLOSSARY.md`「通知種類」(raychiutw/purrdr.server)。
_歸屬_:purrdr.server(`purrdr.server` 已收下,本 repo 只留指向)

**推播外掛安裝**(Push plugin installer):
App 對「一支裝置 × 一台主機」的推播主機端操作：查狀態、安裝(寫推播配對，必要時裝主機外掛)、移除(刪這支裝置的配對，最後一支時移除 Purrdr 裝的外掛)。由主機服務代為執行(SSH 主機經主機橋接)。
_避免_:Push host、推播主機

**通知裝置**(Push device):
定義見 purrdr.server 的 `GLOSSARY.md`「通知裝置」(raychiutw/purrdr.server)。
_歸屬_:purrdr.server(`purrdr.server` 已收下,本 repo 只留指向)

## app 環境

**app 環境**(App environment):
這個 build 是 beta 還是正式,由建置設定決定(`PURRDR_APP_ENVIRONMENT`、`PURRDR_BACKEND_URL`,ADR-0026)。同一個 bundle id、同一個 App Store Connect app。**beta** 只發 TestFlight、連 stage 後台;**正式**是上架的版本、連 production 後台,另外建置、不拿 beta 的 build 送審。APNs 兩個環境都是 production。
_避免_:Debug／Release(那是 Xcode 的建置設定,不是環境)、測試版(太籠統)、頻道(那是主機服務的詞)

**三個 repo 的環境用詞對照**(各 repo 用自己領域的詞,不統一,也不在這裡重新定義別人的詞;定義以各 repo 為準,stage 即 staging):

| 領域 | repo | 詞 | 意思 |
| --- | --- | --- | --- |
| app | purrdr.ios | app 環境:beta／正式 | 這個 build 連哪個後台(beta 是 TestFlight、連 stage;正式是上架、連 production) |
| 主機服務 | purrdr.host | 更新頻道:stable／beta | 主機服務自動更新追哪一種 Release(定義見 purrdr.host 的 `docs/adr/0001-update-channels.md`) |
| 後台 | purrdr.server | 環境:stage／production | 後台 Worker 的部署環境與資料(定義見 purrdr.server 的 `docs/adr/0001-stage-environment.md`) |

對應關係:beta app → stage 後台;正式 app → production 後台。主機服務的更新頻道與 app 環境是各自獨立的設定,app 只負責顯示與切換(#883)。

## 會員

**會員**(Member):
定義見 purrdr.server 的 `GLOSSARY.md`「會員」(raychiutw/purrdr.server)。
_歸屬_:purrdr.server(`purrdr.server` 已收下,本 repo 只留指向)

**帳號頁**(Account):
設定 tab 根頁最上面的帳號卡推入的頁面(#852、ADR-0025,取代頭像鈕開的帳號 sheet):會員資料(名稱、登入方式、登出、刪除會員)、Purrdr Plus 開通(設定 Purrdr Plus 步驟)、主機同步(#853)。App 的偏好在同一個 tab 的「一般」區(見「設定」)。登出與刪除會員是置中的紅字列。「帳號」只是畫面與按鈕的名稱;領域概念仍是會員，說的是使用者身分時用「會員」。
_避免_:會員頁、帳戶、Profile

**設定**(Settings):
第四個 tab(#848、ADR-0025,取代 #503 的「設定併進帳號 sheet」):根頁由上到下是帳號卡、主機清單(每台一列含狀態,可新增主機)、所有主機用量、一般(通知、外觀、聊天與輸入、App 鎖、範例模式,各自是子頁)、支援、關於。`purrdr://settings` 切到這個 tab。偏好只存在這支裝置。
_避免_:帳號與設定 sheet(舊稱,已不存在);「設定」不要和「設定 Purrdr Plus 步驟」(加入會員流程的三步)混用

**設定 Purrdr Plus 步驟**(Plus setup steps):
加入會員流程依序的三步：建立會員 → 開通 Purrdr Plus(可略過) → 開啟通知(只說明到設定分頁選一台主機開啟,#742);主機同步不在加入流程,在帳號頁(#853)。
_避免_:新手引導、Onboarding(那是歡迎頁)

**訂閱**(Subscription):
定義見 purrdr.server 的 `GLOSSARY.md`「訂閱」(raychiutw/purrdr.server)。
_歸屬_:purrdr.server(`purrdr.server` 已收下,本 repo 只留指向)

**主機同步**:
把會員的主機清單(主機名稱、連線方式、使用者名稱、host key 指紋或 HTTPS 位址、主機圖示)存在 Purrdr 後台，讓會員的各支裝置共用。私鑰、密碼與裝置權杖永不同步。與 QR code 匯出匯入並存。
_避免_:Backup、Cloud sync


## 環境對照

(app 環境／更新頻道／stage 的對照表由 #882 填寫:三個 repo 各用自己領域的詞,不統一、不重新定義別人的詞。此節預留位置,#882 只需在這裡寫內容。)
