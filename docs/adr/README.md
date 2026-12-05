# ADR 歸屬

三個 repo 各自編號(#884、spec #881)。跨 repo 引用寫 `repo#ADR-編號`,例如 `purrdr.host#ADR-0010`;沒有前綴的 `ADR-NNNN` 指本 repo。搬到別的 repo 的 ADR **保留原檔號**(所以程式與文件裡既有的引用不必改),之後的新 ADR 各 repo 接著自己的序號。

| 歸屬 | ADR |
|---|---|
| purrdr.host | 0010(HTTPS 經主機服務)、0012(`0012-host-service-resident-agent-observer.md`,常駐 Agent 觀察者)、0019(主機事件日誌,已被 0024 取代)、0023(用量與 context 來源)、0024(聊天直接讀對話紀錄) |
| purrdr.server | 0007(會員與訂閱)、0016(推播主機名稱與種類來自後台)、0017(主機在線狀態心跳) |
| purrdr.ios | 其餘,含跨元件的 0002、0004、0013、0018、0020、0022 |

注意:本 repo 有兩份 0012。`0012-read-herdrchat-and-heeler-source.md`(參考 herdrchat 與 Heeler)留在本 repo;`0012-host-service-resident-agent-observer.md` 屬 purrdr.host。

purrdr.host 與 purrdr.server 各自已有自己的 ADR-0001(更新頻道、stage 環境),與本 repo 的 ADR-0001(clean-room,已被取代)無關,引用時一律加 repo 前綴。

purrdr.server 已收下 0007、0016、0017,本 repo 的對應檔只留一行指向;purrdr.host 的 0010、0012、0019、0023、0024 在對方收下之前保留全文,檔頭有「歸屬」標示;對方合併後再改成一行指向。
