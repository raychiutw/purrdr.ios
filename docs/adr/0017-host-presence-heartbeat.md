# 主機在線狀態：主機服務向後台送心跳，後台只存最新狀態

> **已搬到 purrdr.server**:`purrdr.server#ADR-0017`(https://github.com/raychiutw/purrdr.server/blob/master/docs/adr/0017-host-presence-heartbeat.md)。權威版本在該 repo、保留原檔號,本檔只留指向;本 repo 內既有的 `ADR-0017` 引用仍指這份決策。

> **更新(2026-12,#932)**:舊說法「SSH 主機沒有主機在線狀態」已過時。主機服務必裝(ADR-0018、#783),SSH 只當傳輸(經橋接連主機服務),所以 SSH 與 HTTPS 主機一樣有主機服務、心跳由主機服務自己送,與 app 的連線方式無關。權威內容見 `purrdr.server#ADR-0017`。
