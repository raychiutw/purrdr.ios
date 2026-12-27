# ADR 歸屬

三個 repo 各自編號(#884、spec #881)。跨 repo 引用寫 `repo#ADR-編號`,例如 `purrdr.host#ADR-0010`;沒有前綴的 `ADR-NNNN` 指本 repo。搬到別的 repo 的 ADR **保留原檔號**(所以程式與文件裡既有的引用不必改),之後的新 ADR 各 repo 接著自己的序號。

| 歸屬 | ADR |
|---|---|
| purrdr.host | 0010(HTTPS 經主機服務)、0012(`0012-host-service-resident-agent-observer.md`,常駐 Agent 觀察者)、0019(主機事件日誌,已被 0024 取代)、0023(用量與 context 來源)、0024(聊天直接讀對話紀錄) |
| purrdr.server | 0007(會員與訂閱)、0016(推播主機名稱與種類來自後台)、0017(主機在線狀態心跳) |
| purrdr.ios | 其餘,含跨元件的 0002、0004、0013、0018、0020、0022 |

注意:本 repo 有兩份 0012。`0012-read-herdrchat-and-heeler-source.md`(參考 herdrchat 與 Heeler)留在本 repo;`0012-host-service-resident-agent-observer.md` 屬 purrdr.host。

purrdr.host 與 purrdr.server 各自已有自己的 ADR-0001(更新頻道、stage 環境),與本 repo 的 ADR-0001(clean-room,已被取代)無關,引用時一律加 repo 前綴。

purrdr.server 已收下 0007、0016、0017,purrdr.host 已收下 0010、0012(常駐 Agent 觀察者)、0019、0023、0024;本 repo 的對應檔都只留一行指向(保留原檔號)。

本 repo 較新的 ADR(都屬 purrdr.ios):0025(設定 tab 與頁內按鈕)、0026(beta 與正式 build)、0027(Codex 即時層接共用 daemon)、0028(用量顯示偏好放在所有主機用量頁)、0029(跨 tab 返回與外部入口落點)、0030(Purrdr Plus 單一路徑)、0031(主機檔案管理的同意與降級)、0032(聊天列表以 Tab 為單位、使用者自選即時動態)、0033(一台主機可存多種連線方式、可選自動備援,取代 2026-12-07「不做備援」)、0034(連線資料模型:有序 connections、權杖鍵為主機 × 連線方式)、0035(Beta App 與正式 App 分成兩顆 App,取代 0026 的「同一個 bundle id」)、0036(連線方式憑證生命週期收成一個模組)、0037(終端機畫面判讀歸主機、看不懂回報 unknown,延伸 `purrdr.host#ADR-0024`)、0038(連線方式新增流程屬於主機,由各連線方式自己的 adapter 管到底)、0039(桌面版用 Rust 另做 client,提議中)、0040(顏色收成單一表格,底色由容器決定)、0041(配對驗證碼由 app 自己算,沒有退回選項)。
